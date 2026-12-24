require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ChannelsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:channel) { Spree::Channel.create!(store: store, name: 'Wholesale', code: 'wholesale') }
  let!(:product) { spree_products(:shirt) }

  before { request.headers.merge!(headers) }

  describe 'POST #add_products' do
    let!(:other_product) { spree_products(:cap) }

    before { Spree::ProductPublication.where(channel: channel).delete_all }

    it 'publishes the listed products on the channel' do
      post :add_products, params: {
        id: channel.prefixed_id,
        product_ids: [product.prefixed_id, other_product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2)
      expect(channel.reload.products).to include(product, other_product)
    end

    it 'is idempotent — re-publishing existing products does not duplicate' do
      channel.add_products([product.id])

      expect do
        post :add_products, params: {
          id: channel.prefixed_id, product_ids: [product.prefixed_id]
        }, as: :json
      end.not_to change { Spree::ProductPublication.where(channel: channel).count }

      expect(response).to have_http_status(:ok)
    end

    it 'publishes a product that has no publications yet (first-time onboarding)' do
      fresh = spree_products(:belt)
      Spree::ProductPublication.where(product: fresh).delete_all

      post :add_products, params: {
        id: channel.prefixed_id, product_ids: [fresh.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
      expect(channel.reload.products).to include(fresh)
    end

    it 'does not publish a product owned by another store' do
      other_store = spree_stores(:other)
      cross_store = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      )

      post :add_products, params: {
        id: channel.prefixed_id, product_ids: [cross_store.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(0)
      expect(channel.reload.products).not_to include(cross_store)
    end

    it 'accepts an ISO8601 published_at window' do
      future = 2.days.from_now.change(usec: 0)

      post :add_products, params: {
        id: channel.prefixed_id,
        product_ids: [product.prefixed_id],
        published_at: future.iso8601
      }, as: :json

      expect(response).to have_http_status(:ok)
      publication = Spree::ProductPublication.find_by(channel: channel, product: product)
      expect(publication.published_at).to be_within(1.second).of(future)
    end

    it 'is a no-op when product_ids is empty' do
      expect do
        post :add_products, params: {
          id: channel.prefixed_id, product_ids: []
        }, as: :json
      end.not_to change(Spree::ProductPublication, :count)

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0)
    end

    it '404s when the channel belongs to a different store' do
      foreign_channel = Spree::Channel.create!(name: 'Channel 2', store: spree_stores(:other), code: 'foreign')

      post :add_products, params: {
        id: foreign_channel.prefixed_id, product_ids: [product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #remove_products' do
    let!(:other_product) { spree_products(:cap) }

    before do
      channel.add_products([product.id, other_product.id])
    end

    it 'unpublishes the listed products from the channel' do
      post :remove_products, params: {
        id: channel.prefixed_id,
        product_ids: [product.prefixed_id, other_product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 2)
      expect(channel.reload.products).not_to include(product, other_product)
    end

    it 'leaves untouched products published' do
      post :remove_products, params: {
        id: channel.prefixed_id, product_ids: [product.prefixed_id]
      }, as: :json

      expect(channel.reload.products).not_to include(product)
      expect(channel.reload.products).to include(other_product)
    end

    it 'is a no-op for products not currently on the channel' do
      stray = spree_products(:belt)

      expect do
        post :remove_products, params: {
          id: channel.prefixed_id, product_ids: [stray.prefixed_id]
        }, as: :json
      end.not_to change(Spree::ProductPublication, :count)

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('product_count' => 0)
    end

    it 'is a no-op for products that have no publication on this channel' do
      other_store = spree_stores(:other)
      foreign = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      )

      expect do
        post :remove_products, params: {
          id: channel.prefixed_id,
          product_ids: [product.prefixed_id, foreign.prefixed_id]
        }, as: :json
      end.to change { Spree::ProductPublication.where(channel: channel).count }.by(-1)

      expect(response).to have_http_status(:ok)
      expect(json_response['product_count']).to eq(1)
    end

    it '404s when the channel belongs to a different store' do
      foreign_channel = Spree::Channel.create!(name: 'Channel 3', store: spree_stores(:other), code: 'foreign')

      post :remove_products, params: {
        id: foreign_channel.prefixed_id, product_ids: [product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  { categories: Spree::Category, collections: Spree::Collection }.each do |records, record_class|
    describe "POST #add_#{records} and #remove_#{records}" do
      let!(:record) { record_class.create!(name: 'Summer', store: store) }
      let(:ids_param) { :"#{records.to_s.singularize}_ids" }

      it 'publishes the listed records on the channel, with a window when given, and takes them off again' do
        opens = 1.day.from_now.change(usec: 0)

        post :"add_#{records}", params: { id: channel.prefixed_id, ids_param => [record.prefixed_id], published_at: opens.iso8601 }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).to eq('count' => 1)
        expect(record.publication_for(channel).published_at).to eq(opens)

        post :"remove_#{records}", params: { id: channel.prefixed_id, ids_param => [record.prefixed_id] }, as: :json

        expect(json_response).to eq('count' => 1)
        expect(record.reload.channels).to be_empty
      end

      it 'drops records of another store' do
        foreign = record_class.create!(name: 'Winter', store: spree_stores(:other))

        post :"add_#{records}", params: { id: channel.prefixed_id, ids_param => [foreign.prefixed_id] }, as: :json

        expect(json_response).to eq('count' => 0)
        expect(foreign.reload.channels).to be_empty
      end

      it '404s when the channel belongs to a different store' do
        other_channel = Spree::Channel.create!(name: 'Channel 4', store: spree_stores(:other), code: 'elsewhere')

        post :"add_#{records}", params: { id: other_channel.prefixed_id, ids_param => [record.prefixed_id] }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'POST #create' do
    context 'with create_publishable_api_key' do
      subject { post :create, params: { name: 'Point of Sale', create_publishable_api_key: true }, as: :json }

      it 'creates a publishable key bound to the new channel' do
        subject

        expect(response).to have_http_status(:created)
        key = Spree::Channel.find_by(code: 'point-of-sale').api_keys.sole
        expect([key.name, key.key_type, key.server_side]).to eq(['Point of Sale', 'publishable', true])
      end

      context 'with a secret key that manages settings and API keys' do
        let(:secret_api_key) do
          Spree::ApiKey.create!(
            name: 'API key 1',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: %w[write_settings write_api_keys]
          )
        end
        let(:headers) { api_key_headers }

        it 'creates a key that is not server-side, as the API keys endpoint does' do
          subject

          expect(response).to have_http_status(:created)
          expect(Spree::Channel.find_by(code: 'point-of-sale').api_keys.sole.server_side).to be(false)
        end
      end

      context 'with a secret key that manages settings but not API keys' do
        let(:secret_api_key) do
          Spree::ApiKey.create!(
            name: 'API key 2',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: %w[write_settings]
          )
        end
        let(:headers) { api_key_headers }

        it 'creates the channel without a key' do
          expect { subject }.not_to change(Spree::ApiKey, :count)
          expect(response).to have_http_status(:created)
          expect(Spree::Channel.exists?(code: 'point-of-sale')).to be(true)
        end
      end

      context 'as a staff member who manages settings but not API keys' do
        let(:admin_user) do
          Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
            Spree::RoleUser.create!(
              user: user,
              role: Spree::Role.create!(name: 'Settings', resource: store, permissions: %w[write_settings])
            )
          end
        end

        it 'creates the channel without a key' do
          expect { subject }.not_to change(Spree::ApiKey, :count)
          expect(response).to have_http_status(:created)
          expect(Spree::Channel.exists?(code: 'point-of-sale')).to be(true)
        end
      end
    end

    it 'creates no key by default' do
      post :create, params: { name: 'Point of Sale' }, as: :json

      expect(Spree::Channel.find_by(code: 'point-of-sale').api_keys).to be_empty
    end

    it 'creates a new channel and demotes the previous default when default=true' do
      previous_default = store.default_channel
      expect(previous_default).to be_present
      expect(previous_default.default).to be true

      post :create, params: {
        name: 'Point of Sale', code: 'pos', active: true, default: true
      }, as: :json

      expect(response).to have_http_status(:created)
      new_channel = Spree::Channel.find_by(code: 'pos')
      expect(new_channel.default).to be true
      expect(previous_default.reload.default).to be false
    end

    it 'leaves the existing default in place when default=false' do
      previous_default = store.default_channel

      post :create, params: {
        name: 'Point of Sale', code: 'pos', active: true, default: false
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Channel.find_by(code: 'pos').default).to be false
      expect(previous_default.reload.default).to be true
    end

    it 'persists the storefront gating preferences' do
      post :create, params: {
        name: 'B2B Portal', code: 'b2b',
        storefront_access: 'login_required',
        guest_checkout: false
      }, as: :json

      expect(response).to have_http_status(:created)

      created = Spree::Channel.find_by(code: 'b2b')
      expect(created.preferred_storefront_access).to eq('login_required')
      expect(created.preferred_guest_checkout).to be(false)
    end
  end

  describe 'PATCH #update' do
    it 'promotes a non-default channel and demotes the previous default' do
      previous_default = store.default_channel
      expect(channel.default).to be false

      patch :update, params: { id: channel.prefixed_id, default: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(channel.reload.default).to be true
      expect(previous_default.reload.default).to be false
    end

    it 'persists order_routing_strategy' do
      patch :update, params: {
        id: channel.prefixed_id,
        order_routing_strategy: 'rules'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['order_routing_strategy']).to eq('rules')
      expect(channel.reload.preferred_order_routing_strategy).to eq('Spree::OrderRouting::Strategy::Rules')
    end

    it 'clears the channel-level override when set to null' do
      channel.update!(preferred_order_routing_strategy: 'Spree::OrderRouting::Strategy::Rules')

      patch :update, params: {
        id: channel.prefixed_id,
        order_routing_strategy: nil
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(channel.reload.preferred_order_routing_strategy).to be_blank
    end

    it 'persists the storefront gating preferences' do
      patch :update, params: {
        id: channel.prefixed_id,
        storefront_access: 'prices_hidden',
        guest_checkout: false
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['storefront_access']).to eq('prices_hidden')
      expect(json_response['guest_checkout']).to be(false)

      channel.reload
      expect(channel.preferred_storefront_access).to eq('prices_hidden')
      expect(channel.preferred_guest_checkout).to be(false)
    end

    it 'clears the gating overrides back to store inheritance when set to null' do
      channel.update!(preferred_storefront_access: 'login_required', preferred_guest_checkout: false)

      patch :update, params: {
        id: channel.prefixed_id,
        storefront_access: nil,
        guest_checkout: nil
      }, as: :json

      expect(response).to have_http_status(:ok)

      channel.reload
      expect(channel.preferred_storefront_access).to be_nil
      expect(channel.preferred_guest_checkout).to be_nil
    end

    it 'rejects an invalid storefront access value with 422 and keeps the existing override' do
      channel.update!(preferred_storefront_access: 'prices_hidden')

      patch :update, params: {
        id: channel.prefixed_id,
        storefront_access: 'members_only'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
      expect(channel.reload.preferred_storefront_access).to eq('prices_hidden')
    end
  end

  describe 'DELETE #destroy' do
    it 'destroys a non-default channel' do
      expect { delete :destroy, params: { id: channel.prefixed_id }, as: :json }
        .to change(Spree::Channel, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    it 'refuses to delete the default channel with 422' do
      default_channel = store.default_channel

      expect { delete :destroy, params: { id: default_channel.prefixed_id }, as: :json }
        .not_to change(Spree::Channel, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
    end
  end
  describe 'fulfillment-origin allowlist' do
    let!(:channel) { Spree::Channel.create!(name: 'Channel 5', code: 'channel-5', store: store) }
    let!(:warehouse) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        name: 'Channel Warehouse'
      )
    end

    it 'replaces the allowlist and serializes prefixed ids' do
      patch :update, params: { id: channel.prefixed_id, stock_location_ids: [warehouse.prefixed_id] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['stock_location_ids']).to eq([warehouse.prefixed_id])

      patch :update, params: { id: channel.prefixed_id, stock_location_ids: [] }, as: :json
      expect(json_response['stock_location_ids']).to eq([])
    end

    it 'rejects a cross-store location with 404' do
      foreign = Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: spree_stores(:other)
      )

      patch :update, params: { id: channel.prefixed_id, stock_location_ids: [foreign.prefixed_id] }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'default catalog' do
    let!(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }

    it 'sets the default catalog and serializes its prefixed id' do
      patch :update, params: { id: channel.prefixed_id, default_catalog_id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['default_catalog_id']).to eq(catalog.prefixed_id)
      expect(channel.reload.default_catalog).to eq(catalog)
    end

    it 'clears the default catalog when set to null, restoring every published product' do
      channel.update!(default_catalog: catalog)

      patch :update, params: { id: channel.prefixed_id, default_catalog_id: nil }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['default_catalog_id']).to be_nil
      expect(channel.reload.default_catalog).to be_nil
    end

    it 'rejects a cross-store catalog with 404' do
      foreign = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: spree_stores(:other))

      patch :update, params: { id: channel.prefixed_id, default_catalog_id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(channel.reload.default_catalog).to be_nil
    end
  end
end
