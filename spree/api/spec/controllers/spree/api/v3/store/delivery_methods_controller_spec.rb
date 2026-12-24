require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::DeliveryMethodsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:shipping_method) do
    Spree::DeliveryMethod.create!(
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
      name: 'Standard',
      storefront_visible: true
    )
  end
  let!(:pickup_method) do
    Spree::DeliveryMethod.create!(
      fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
      name: 'Store pickup',
      storefront_visible: true
    )
  end
  let!(:hidden_method) do
    Spree::DeliveryMethod.create!(
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
      name: 'Internal',
      storefront_visible: false
    )
  end

  before { request.headers['X-Spree-Api-Key'] = api_key.token }

  describe 'GET #index' do
    it 'lists storefront-visible delivery methods' do
      get :index, params: {}, as: :json

      names = json_response['data'].map { |row| row['name'] }
      expect(names).to include('Standard', 'Store pickup')
      expect(names).not_to include('Internal')
    end

    it 'filters by fulfillment_type' do
      get :index, params: { fulfillment_type: 'pickup' }, as: :json

      expect(json_response['data'].map { |row| row['name'] }).to eq(['Store pickup'])
    end
  end

  describe 'GET #pickup_locations' do
    let!(:pickup_location) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Downtown',
        pickup_enabled: true
      )
    end
    let!(:warehouse) { spree_stock_locations(:warehouse).tap { |location| location.update!(pickup_enabled: false) } }

    it 'lists pickup-enabled stock locations' do
      get :pickup_locations, params: { id: pickup_method.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      names = json_response['data'].map { |row| row['name'] }
      expect(names).to include('Downtown')
      expect(names).not_to include('Warehouse')
    end

    context 'when the method has configured pickup locations' do
      let!(:uptown) do
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          name: 'Uptown',
          pickup_enabled: true
        )
      end

      it 'lists only the configured locations' do
        pickup_method.pickup_locations << pickup_location

        get :pickup_locations, params: { id: pickup_method.prefixed_id }, as: :json

        expect(json_response['data'].map { |row| row['name'] }).to eq(['Downtown'])
      end
    end

    context 'with a cart the caller cannot access' do
      let(:foreign_cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: spree_customers(:jane)) } }

      it 'refuses instead of leaking coverage results' do
        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: foreign_cart.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
      end

      it 'allows access to a guest cart with its token' do
        foreign_cart.update_columns(customer_id: nil)
        request.headers['x-spree-token'] = foreign_cart.token

        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: foreign_cart.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
      end

      it "asks for a sign-in on a customer's cart presented with only its token" do
        request.headers['x-spree-token'] = foreign_cart.token

        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: foreign_cart.prefixed_id }, as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when the location pickup_stock_policy is any' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: nil) } }

      before { request.headers['x-spree-token'] = cart.token }

      it 'keeps the location even without local stock' do
        pickup_location.update!(pickup_stock_policy: 'any')
        pickup_location.stock_level_or_create(cart.line_items.first.variant).set_count_on_hand(0)

        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: cart.prefixed_id }, as: :json

        expect(json_response['data'].map { |row| row['name'] }).to include('Downtown')
      end
    end

    context 'with a cart' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: nil) } }
      let(:variant) { cart.line_items.first.variant }
      before do
        request.headers['x-spree-token'] = cart.token
      end

      it 'keeps locations that can fulfill the whole cart from local stock' do
        pickup_location.stock_level_or_create(variant).set_count_on_hand(10)

        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: cart.prefixed_id }, as: :json

        expect(json_response['data'].map { |row| row['name'] }).to include('Downtown')
      end

      it 'drops locations without local stock for the cart' do
        pickup_location.stock_level_or_create(variant).set_count_on_hand(0)

        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: cart.prefixed_id }, as: :json

        expect(json_response['data'].map { |row| row['name'] }).not_to include('Downtown')
      end

      it 'ignores items the counter will never hand over (mixed cart with a tracked digital item)' do
        pickup_location.stock_level_or_create(variant).set_count_on_hand(10)

        digital_product = spree_products(:cap).tap do |product|
          product.update!(delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: store, name: 'Digital'))
        end
        Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: digital_product.default_variant)

        get :pickup_locations, params: { id: pickup_method.prefixed_id, cart_id: cart.prefixed_id }, as: :json

        expect(json_response['data'].map { |row| row['name'] }).to include('Downtown')
      end
    end
  end

  describe 'GET #pickup_points' do
    it 'returns 404 when the method has no pickup point provider' do
      get :pickup_points, params: { id: pickup_method.prefixed_id, latitude: 52.2, longitude: 21.0 }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'with a provider configured' do
      before do
        test_provider = Class.new(Spree::PickupPointProvider::Base) do
          def find_nearby(latitude:, longitude:, limit: 20)
            [Spree::PickupPointOption.new(external_id: 'LOCKER1', name: 'Locker One', city: 'Warsaw', provider: 'test')]
          end

          def find_by_external_id(external_id)
            return unless external_id == 'LOCKER1'

            Spree::PickupPointOption.new(external_id: 'LOCKER1', name: 'Locker One', city: 'Warsaw', provider: 'test')
          end
        end
        stub_const('TestPickupPointProvider', test_provider)
        allow(Spree).to receive(:pickup_point_providers).and_return([test_provider])
        # update_columns: 'pickup_point' is deferred to 6.1 and no longer a
        # registered fulfillment type, but the endpoint still serves rows
        # carrying it (created before the deferral or via an extension).
        pickup_method.update_columns(fulfillment_provider: 'Spree::FulfillmentProvider::PickupPoint', pickup_point_provider: 'TestPickupPointProvider')
      end

      it 'returns nearby points' do
        get :pickup_points, params: { id: pickup_method.prefixed_id, latitude: 52.2, longitude: 21.0 }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].first['external_id']).to eq('LOCKER1')
        expect(json_response['data'].first['name']).to eq('Locker One')
      end

      it 'requires coordinates' do
        get :pickup_points, params: { id: pickup_method.prefixed_id }, as: :json

        expect(response).to have_http_status(:bad_request)
      end
    end
  end
end
