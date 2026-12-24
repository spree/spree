require 'spec_helper'
require 'spree/testing_support/label_provider'

RSpec.describe Spree::Api::V3::Admin::Orders::FulfillmentsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:shipment) { order.fulfillments.first }

  let(:foreign_stock_location) do
    Spree::StockLocation.create!(
      name: 'Location 1',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: spree_stores(:other)
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns fulfillments for the order' do
      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].length).to eq(1)
    end
  end

  describe 'GET #show' do
    it 'returns the fulfillment' do
      get :show, params: { order_id: order.prefixed_id, id: shipment.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(shipment.prefixed_id)
      expect(json_response['number']).to eq(shipment.number)
      expect(json_response['status']).to eq(shipment.state)
    end

    it 'finds the fulfillment by the key the shipping system knows it by' do
      shipment.set_external_id('wms', 'SHIP-1')

      get :show, params: { order_id: order.prefixed_id, id: 'external:wms:SHIP-1' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(shipment.prefixed_id)
      expect(json_response['external_references']).to eq('wms' => 'SHIP-1')
    end

    # A replayed create becomes an update, which must not receive the keys
    # that only shape a new fulfillment.
    it 'updates rather than re-creating when a shipping system replays a known key' do
      shipment.set_external_id('wms', 'SHIP-1')

      expect do
        post :create, params: {
          order_id: order.prefixed_id, stock_location_id: shipment.stock_location.prefixed_id, tracking: 'TRACK-9',
          status: 'shipped', cost: '9.99', items: [{ item_id: order.line_items.first.prefixed_id, quantity: 1 }],
          external_references: { wms: 'SHIP-1' }
        }, as: :json
      end.not_to change(Spree::Fulfillment, :count)

      expect(response).to have_http_status(:ok)
      shipment.reload
      expect(shipment.tracking).to eq('TRACK-9')
      expect(shipment.status).to eq('unfulfilled')
    end
  end

  describe 'POST #create' do
    it 'creates a fulfillment with every unfulfilled item when items are omitted' do
      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        tracking: 'INPOST-123'
      }, as: :json

      expect(response).to have_http_status(:created), "Expected 201 but got #{response.status}: #{response.body}"
      expect(json_response['id']).to start_with('ful_')
      expect(json_response['tracking']).to eq('INPOST-123')
      expect(json_response['items'].sum { |item| item['quantity'] }).to eq(order.line_items.sum(:quantity))
      expect(order.reload.shipments.count).to eq(1)
      expect(Spree::Fulfillment.exists?(shipment.id)).to be(false)
    end

    it 'creates a fulfillment for explicit items, keeping the source shipment' do
      other_order = spree_orders(:ready_to_ship_pair)
      line_item = other_order.line_items.first

      post :create, params: {
        order_id: other_order.prefixed_id,
        stock_location_id: other_order.fulfillments.first.stock_location.prefixed_id,
        items: [{ item_id: line_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['items']).to contain_exactly(
        'item_id' => line_item.prefixed_id, 'variant_id' => line_item.variant.prefixed_id, 'quantity' => 1
      )
      expect(other_order.reload.shipments.count).to eq(2)
    end

    it 'attaches the delivery method as the selected rate' do
      delivery_method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )

      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        delivery_method_id: delivery_method.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:created)
      fulfillment = order.reload.shipments.first
      expect(fulfillment.delivery_method).to eq(delivery_method)
    end

    it 'refuses a delivery method from another store' do
      delivery_method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: Spree::Store.create!(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com', mail_from_address: 'no-reply@example.com',
                                    default_currency: 'USD', supported_currencies: 'USD,EUR,GBP')
      )

      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        delivery_method_id: delivery_method.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it "registers an already-shipped fulfillment with status: 'shipped' and an explicit cost" do
      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        tracking: 'DPD-42',
        cost: '7.42',
        status: 'shipped'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('fulfilled')
      expect(json_response['fulfilled_at']).to be_present
      expect(BigDecimal(json_response['cost'])).to eq(BigDecimal('7.42'))
      expect(order.reload.fulfillment_status).to eq('fulfilled')
    end

    it 'returns 422 for a non-completed order' do
      draft_order = spree_orders(:draft)

      post :create, params: {
        order_id: draft_order.prefixed_id,
        stock_location_id: draft_order.fulfillments.first.stock_location.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.fulfillments.errors.order_not_completed'))
    end

    it 'returns 422 when the requested quantity exceeds the unfulfilled quantity' do
      line_item = order.line_items.first

      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        items: [{ item_id: line_item.prefixed_id, quantity: 99 }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to include('exceeds its unfulfilled quantity')
    end

    it 'returns 422 for a malformed or non-positive quantity' do
      line_item = order.line_items.first

      ['abc', -1].each do |bad_quantity|
        post :create, params: {
          order_id: order.prefixed_id,
          stock_location_id: shipment.stock_location.prefixed_id,
          items: [{ item_id: line_item.prefixed_id, quantity: bad_quantity }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to include('must be a positive integer')
      end
    end

    it 'returns 404 for an item belonging to another order' do
      foreign_line_item = spree_orders(:other_ready_to_ship).line_items.first

      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        items: [{ item_id: foreign_line_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 're-sends a canceled replacement fulfillment named as the source' do
      line_item = order.line_items.first
      replacement_variant = Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: line_item.product
      )
      canceled = order.fulfillments.create!(stock_location: shipment.stock_location, cost: 0, status: 'canceled')
      canceled.fulfillment_items.create!(order: order, line_item: line_item, variant: replacement_variant, quantity: 1, status: 'on_hand', replacement: true)

      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        source_fulfillment_id: canceled.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:created), response.body
      expect(json_response['items']).to contain_exactly(include('variant_id' => replacement_variant.prefixed_id, 'quantity' => 1))
      expect(shipment.reload.fulfillment_items.where(line_item: line_item).sum(:quantity)).to eq(line_item.quantity)
    end

    it 'returns 404 for a source fulfillment belonging to another order' do
      foreign_fulfillment = spree_orders(:other_ready_to_ship).fulfillments.first

      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: shipment.stock_location.prefixed_id,
        source_fulfillment_id: foreign_fulfillment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign_fulfillment.reload.fulfillment_items).to be_present
    end
  end

  describe 'POST #create with a stock location of another store' do
    it 'is not found' do
      post :create, params: {
        order_id: order.prefixed_id,
        stock_location_id: foreign_stock_location.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #update' do
    it 'refuses a stock location of another store' do
      patch :update, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        stock_location_id: foreign_stock_location.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(shipment.reload.stock_location).not_to eq(foreign_stock_location)
    end

    # Moving a parcel is checked like creating or splitting one: the target
    # location must be one this staff member may see, not just any of the store's.
    context 'as staff who can manage fulfillments but not stock locations' do
      let(:limited_role) do
        Spree::Role.create!(
          name: 'fulfillment_only',
          resource: store,
          permissions: %w[read_orders write_orders read_fulfillments write_fulfillments]
        )
      end
      let(:limited_admin) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap { |user| user.spree_roles << limited_role }
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(limited_admin, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end
      let(:other_location) do
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: store,
          name: 'Back office'
        )
      end

      it 'refuses a stock location it cannot see' do
        patch :update, params: {
          order_id: order.prefixed_id,
          id: shipment.prefixed_id,
          stock_location_id: other_location.prefixed_id
        }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(shipment.reload.stock_location).not_to eq(other_location)
      end

      it 'still updates the rest of the fulfillment' do
        patch :update, params: {
          order_id: order.prefixed_id,
          id: shipment.prefixed_id,
          tracking: '1Z999AA10123456784'
        }, as: :json

        expect(response).to have_http_status(:ok)
      end
    end

    it 'updates fulfillment tracking' do
      patch :update, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        tracking: '1Z999AA10123456784'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(shipment.reload.tracking).to eq('1Z999AA10123456784')
    end

    it 'selects a delivery rate by prefixed ID' do
      new_rate = Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 3',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: spree_fulfillments(:empty_parcel),
        shipment: shipment,
        cost: 20,
        selected: false
      )

      patch :update, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        selected_delivery_rate_id: new_rate.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok), "Expected 200 but got #{response.status}: #{response.body}"
      expect(shipment.reload.selected_shipping_rate).to eq(new_rate)
    end

    it 'ignores a state parameter' do
      original_state = shipment.state

      patch :update, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        state: 'shipped'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(shipment.reload.state).to eq(original_state)
      expect(shipment.status).not_to eq('fulfilled')
    end
  end

  describe 'PATCH #fulfill' do
    it 'marks the fulfillment as shipped' do
      shipment.update!(status: 'unfulfilled')

      patch :fulfill, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('fulfilled')
    end

    it 'stores the tracking number passed with the shipment' do
      patch :fulfill, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        tracking: '1Z999'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(shipment.reload.tracking).to eq('1Z999')
    end

    it 'passes the notification flag through to the workflow' do
      expect(Spree.fulfillment_fulfill_workflow).to receive(:call).
        with(hash_including(notify_customer: false)).
        and_call_original

      patch :fulfill, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        notify_customer: false
      }, as: :json

      expect(response).to have_http_status(:ok)
    end

    it 'notifies by default when the flag is omitted' do
      expect(Spree.fulfillment_fulfill_workflow).to receive(:call).
        with(hash_including(notify_customer: true)).
        and_call_original

      patch :fulfill, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
    end

    context 'with a subset of items' do
      let!(:order) do
        spree_orders(:ready_to_ship_pair).tap do |placed|
          placed.line_items.each { |line_item| line_item.update_columns(quantity: 2) }
          placed.fulfillments.first.fulfillment_items.update_all(quantity: 2)
          placed.reload
        end
      end

      # The response is the newly split fulfillment, not the one addressed in
      # the URL — that one keeps the remainder and stays open.
      it 'ships only the requested quantity and returns the shipped fulfillment' do
        patch :fulfill, params: {
          order_id: order.prefixed_id,
          id: shipment.prefixed_id,
          items: [{ item_id: order.line_items.first.prefixed_id, quantity: 1 }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('fulfilled')
        expect(json_response['id']).not_to eq(shipment.prefixed_id)

        expect(shipment.reload).not_to be_fulfilled
        expect(order.reload.fulfillment_status).to eq('partial')
      end

      it 'rejects a quantity the fulfillment does not hold' do
        patch :fulfill, params: {
          order_id: order.prefixed_id,
          id: shipment.prefixed_id,
          items: [{ item_id: order.line_items.first.prefixed_id, quantity: 99 }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(shipment.reload).not_to be_fulfilled
      end

      it '404s on a line item belonging to another order' do
        other_item = spree_orders(:draft).line_items.first

        patch :fulfill, params: {
          order_id: order.prefixed_id,
          id: shipment.prefixed_id,
          items: [{ item_id: other_item.prefixed_id, quantity: 1 }]
        }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'PATCH #cancel' do
    it 'cancels the fulfillment' do
      patch :cancel, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('canceled')
    end
  end

  describe 'PATCH #mark_delivered' do
    before do
      Spree.fulfillment_fulfill_workflow.call(fulfillment: shipment)
      shipment.reload
    end

    it 'records confirmed receipt' do
      patch :mark_delivered, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('delivered')
      expect(json_response['delivered_at']).to be_present
    end

    it 'accepts the time the carrier reported' do
      arrived = 3.hours.ago

      patch :mark_delivered, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        delivered_at: arrived.iso8601
      }, as: :json

      expect(Time.parse(json_response['delivered_at'])).to be_within(1.second).of(arrived)
    end

    it 'refuses a fulfillment that never shipped' do
      shipment.update!(status: 'unfulfilled')

      patch :mark_delivered, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #split' do
    it 'splits items to a new fulfillment at a different stock location' do
      variant = shipment.inventory_units.first.variant
      target_stock_location = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Warehouse 2'
      )
      target_stock_location.stock_levels.find_or_create_by(variant: variant).set_count_on_hand(10)

      patch :split, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        variant_id: variant.prefixed_id,
        quantity: 1,
        stock_location_id: target_stock_location.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok), "Expected 200 but got #{response.status}: #{response.body}"
      expect(json_response['data']).to be_an(Array)
    end

    it 'refuses a stock location of another store' do
      variant = shipment.inventory_units.first.variant

      patch :split, params: {
        order_id: order.prefixed_id,
        id: shipment.prefixed_id,
        variant_id: variant.prefixed_id,
        quantity: 1,
        stock_location_id: foreign_stock_location.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    # Only units of the requested variant count towards what can move, and a
    # split never takes more than the parcel holds of it (V-3870).
    context 'when the fulfillment holds two variants' do
      let!(:order) { spree_orders(:ready_to_ship_pair) }
      let(:variant) { order.line_items.first.variant }

      def split(quantity)
        patch :split, params: {
          order_id: order.prefixed_id, id: shipment.prefixed_id,
          variant_id: variant.prefixed_id, quantity: quantity
        }, as: :json
      end

      it 'refuses a quantity above what the fulfillment holds of the variant' do
        expect { split(5) }.not_to change { order.fulfillment_items.sum(:quantity) }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq('Quantity is more than the 1 unit of this variant the fulfillment holds')
        expect(order.fulfillments.count).to eq(1)
      end

      it 'refuses a variant the fulfillment no longer holds' do
        elsewhere = order.fulfillments.create!(stock_location: shipment.stock_location)
        shipment.fulfillment_items.where(variant: variant).update_all(fulfillment_id: elsewhere.id)

        split(1)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq('Variant is not in this fulfillment')
      end

      it 'refuses a quantity that is not a whole number' do
        expect { split('1.5') }.not_to change { order.fulfillments.count }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq('Quantity is not a number')
      end

      it 'refuses a quantity that is not a whole number when moving to another stock location' do
        other_location = Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: store,
          name: 'Back office'
        )

        patch :split, params: {
          order_id: order.prefixed_id, id: shipment.prefixed_id, variant_id: variant.prefixed_id,
          quantity: 'abc', stock_location_id: other_location.prefixed_id
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to include('Quantity is not a number')
      end

      it 'moves exactly the requested units of the variant' do
        split(1)

        expect(response).to have_http_status(:ok)
        expect(order.fulfillment_items.group(:variant_id).sum(:quantity)).to eq(order.line_items.to_h { |item| [item.variant_id, item.quantity] })
      end
    end
  end
end
