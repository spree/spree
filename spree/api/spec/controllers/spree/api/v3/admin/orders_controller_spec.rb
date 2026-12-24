require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::OrdersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:empty) }

  describe 'GET #index' do
    subject { get :index, params: {}, as: :json }

    before { request.headers.merge!(headers) }

    it 'returns orders list' do
      store.orders.where.not(id: order).delete_all
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].length).to eq(1)
      expect(json_response['data'].first['id']).to eq(order.prefixed_id)
    end

    it 'includes admin-only fields' do
      subject

      data = json_response['data'].first
      expect(data).to have_key('considered_risky')
    end

    it 'returns pagination metadata' do
      subject

      expect(json_response['meta']).to include('page', 'limit', 'count', 'pages')
    end

    context 'with ransack filtering' do
      let!(:completed_order) { spree_orders(:placed) }

      it 'filters by completion' do
        store.orders.where.not(id: [order, completed_order]).delete_all

        get :index, params: { q: { completed_at_not_null: 1 } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].length).to eq(1)
        expect(json_response['data'].first['id']).to eq(completed_order.prefixed_id)
      end

      context 'filtering by channel_id' do
        let(:pos_channel) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }
        let!(:pos_order) { spree_orders(:empty).tap { |order| order.update!(channel: pos_channel) } }
        let!(:default_channel_order) { spree_orders(:other_empty).tap { |order| order.update!(channel: store.default_channel) } }

        it 'returns only orders on the requested channel via channel_id_eq' do
          get :index, params: { q: { channel_id_eq: pos_channel.id } }, as: :json

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |o| o['id'] }
          expect(ids).to include(pos_order.prefixed_id)
          expect(ids).not_to include(default_channel_order.prefixed_id)
        end

        it 'returns orders across multiple channels via channel_id_in' do
          get :index, params: { q: { channel_id_in: [pos_channel.id, store.default_channel.id] } }, as: :json

          expect(response).to have_http_status(:ok)
          ids = json_response['data'].map { |o| o['id'] }
          expect(ids).to include(pos_order.prefixed_id, default_channel_order.prefixed_id)
        end
      end

      context 'filtering by market and locale' do
        let(:market) do
          Spree::Market.create!(
            countries: [Spree::Country.by_iso('FR')],
            name: 'Market 1',
            currency: 'USD',
            default_locale: 'en',
            store: store
          )
        end
        let!(:market_order) { spree_orders(:empty).tap { |order| order.update_columns(market_id: market.id, locale: 'de') } }

        it 'returns only orders in the requested market via a prefixed market_id_in' do
          get :index, params: { q: { market_id_in: [market.prefixed_id] } }, as: :json

          expect(json_response['data'].map { |o| o['id'] }).to eq([market_order.prefixed_id])
          expect(json_response['data'].first['market']['name']).to eq(market.name)
        end

        it 'returns only orders in the requested locale via locale_in' do
          get :index, params: { q: { locale_in: ['de'] } }, as: :json

          expect(json_response['data'].map { |o| o['id'] }).to eq([market_order.prefixed_id])
        end
      end

      context 'filtering by the shopping agent' do
        let!(:agent_order) do
          spree_orders(:empty).tap do |order|
            Spree::Order.where(id: order.id).update_all(agent_user_agent: 'ExampleShopper/1.0')
          end
        end

        it 'returns orders whose agent matches, or only orders an agent started' do
          get :index, params: { q: { agent_user_agent_cont: 'ExampleShopper' } }, as: :json
          expect(json_response['data'].pluck('id')).to eq([agent_order.prefixed_id])

          get :index, params: { q: { agent_user_agent_present: '1' } }, as: :json
          expect(json_response['data'].pluck('id')).to eq([agent_order.prefixed_id])
        end
      end
    end

    context 'with q[search] (full-text search)' do
      let!(:matching_order) { Spree::Order.create!(store: store, email: 'jane.doe@example.com') }
      let!(:non_matching_order) { Spree::Order.create!(store: store, email: 'someone-else@example.com') }

      it 'matches by order number substring' do
        substring = matching_order.number[1..6] # 'R' + 6 chars is unique enough to not collide
        get :index, params: { q: { search: substring } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |o| o['id'] }
        expect(ids).to include(matching_order.prefixed_id)
      end

      it 'matches by exact email' do
        get :index, params: { q: { search: 'jane.doe@example.com' } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |o| o['id'] }
        expect(ids).to include(matching_order.prefixed_id)
        expect(ids).not_to include(non_matching_order.prefixed_id)
      end

      it 'returns no results when nothing matches' do
        get :index, params: { q: { search: 'xqzwkj-no-such-order' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data']).to be_empty
      end
    end

    # What an operator needs from the list once a checkout can divide across
    # sellers: which seller a row belongs to, which purchase it was part of,
    # and the ability to narrow to either. The dashboard's columns send
    # prefixed ids, so that is what these filter on.
    context 'on a marketplace' do
      let(:seller) do
        Spree::Seller.create!(
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store,
          name: 'Sparks Audio'
        )
      end
      let(:other_seller) do
        Spree::Seller.create!(
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store,
          name: 'Quill Books'
        )
      end
      let(:group) do
        Spree::OrderGroup.create!(
          customer: spree_customers(:jane),
          currency: 'USD',
          email: 'buyer@example.com',
          store: store
        )
      end

      let!(:seller_order) { spree_orders(:placed).tap { |order| order.update!(order_group: group, seller: seller) } }
      let!(:first_party_order) { spree_orders(:other_placed).tap { |order| order.update!(order_group: group) } }
      let!(:ungrouped_order) { spree_orders(:third_placed).tap { |order| order.update!(seller: other_seller) } }

      def row_for(record)
        json_response['data'].find { |row| row['number'] == record.number }
      end

      def numbers
        json_response['data'].map { |row| row['number'] }
      end

      it 'names the seller on each row' do
        get :index, as: :json

        expect(row_for(seller_order)['seller_id']).to eq(seller.prefixed_id)
      end

      it 'carries the whole profile when asked to expand it' do
        get :index, params: { expand: 'seller' }, as: :json

        expect(row_for(seller_order)['seller']['name']).to eq('Sparks Audio')
      end

      # The operator's view of a seller carries billing and payout settings,
      # so a key cleared only for orders gets the id and no more.
      context 'with a key that reads orders but not sellers' do
        let(:orders_key) do
          Spree::ApiKey.create!(
            name: 'API key 1',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: ['read_orders']
          )
        end
        let(:headers) { { 'x-spree-api-key' => orders_key.plaintext_token } }

        it 'does not embed the seller through expand' do
          get :index, params: { expand: 'seller' }, as: :json

          expect(response).to have_http_status(:ok)
          expect(row_for(seller_order)).not_to have_key('seller')
          expect(row_for(seller_order)['seller_id']).to eq(seller.prefixed_id)
        end
      end

      it 'leaves the operator’s own order without a seller' do
        get :index, as: :json

        expect(row_for(first_party_order)['seller_id']).to be_nil
        expect(row_for(first_party_order)['seller']).to be_nil
      end

      it 'names the purchase a row was part of' do
        get :index, as: :json

        expect(row_for(seller_order)['order_group_id']).to eq(group.prefixed_id)
      end

      it 'leaves an ungrouped order without a purchase' do
        get :index, as: :json

        expect(row_for(ungrouped_order)['order_group_id']).to be_nil
      end

      it 'narrows to one seller' do
        get :index, params: { q: { seller_id_eq: seller.prefixed_id } }, as: :json

        expect(numbers).to contain_exactly(seller_order.number)
      end

      it 'narrows to several sellers at once, as the picker sends them' do
        get :index, params: { q: { seller_id_in: [seller.prefixed_id, other_seller.prefixed_id] } }, as: :json

        expect(numbers).to contain_exactly(seller_order.number, ungrouped_order.number)
      end

      it 'narrows to the orders of one purchase' do
        get :index, params: { q: { order_group_id_eq: group.prefixed_id } }, as: :json

        expect(numbers).to contain_exactly(seller_order.number, first_party_order.number)
      end
    end

    context 'without authentication' do
      let(:headers) { {} }

      it 'returns 401 unauthorized' do
        subject
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'GET #show' do
    it "expands each line's custom fields in one read" do
      placed = spree_orders(:placed_pair)
      engraving = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store
      )
      placed.line_items.each_with_index { |line_item, index| line_item.set_custom_field(engraving, "Name #{index}") }

      get :show, params: { id: placed.prefixed_id, expand: 'items.custom_fields' }, as: :json

      expect(json_response['items'].map { |item| item['custom_fields'].pluck('value') }).to contain_exactly(['Name 0'], ['Name 1'])
    end

    it 'expands the originating cart on a placed order' do
      cart = spree_carts(:filled)
      cart.update_columns(completed_at: Time.current)
      placed = spree_orders(:placed).tap { |order| order.update!(cart_id: cart.id) }

      get :show, params: { id: placed.prefixed_id, expand: 'cart' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['cart_id']).to eq(cart.prefixed_id)
      expect(json_response['cart']['id']).to eq(cart.prefixed_id)
      expect(json_response['cart']['completed_at']).to be_present
    end

    it "expands a grouped order's shares of the group's payments" do
      group = Spree::OrderGroup.create!(
        customer: spree_customers(:jane),
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      )
      child = spree_orders(:placed).tap { |order| order.update!(order_group: group) }
      payment = Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        source: spree_credit_cards(:ready_to_ship),
        response_code: 'BGS-1',
        order: nil,
        cart: nil,
        order_group: group,
        amount: 100
      )
      split = Spree::PaymentSplit.create!(
        currency: 'USD',
        refunded_amount: 0,
        payment: payment,
        order: child,
        authorized_amount: 100,
        captured_amount: 100
      )

      get :show, params: { id: child.prefixed_id, expand: 'payment_splits' }, as: :json

      row = json_response['payment_splits'].first
      expect(row['id']).to eq(split.prefixed_id)
      expect(row).to include('payment_id' => payment.prefixed_id, 'payment_number' => payment.number,
                             'order_id' => child.prefixed_id, 'captured_amount' => '100.00')
    end

    subject { get :show, params: { id: order.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    it 'returns the order' do
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(order.prefixed_id)
      expect(json_response['number']).to eq(order.number)
    end

    it 'includes admin-only fields' do
      subject

      expect(json_response).to have_key('considered_risky')
      expect(json_response).to have_key('internal_note')
    end

    context 'with non-existent order' do
      it 'returns 404' do
        get :show, params: { id: 'or_nonexistent' }, as: :json
        expect(response).to have_http_status(:not_found)
      end
    end

    # A gift card code is spendable, and gift cards are their own permission.
    context 'with a key that reads orders but not gift cards' do
      let(:orders_key) do
        Spree::ApiKey.create!(
          name: 'API key 2',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )
      end
      let(:headers) { { 'x-spree-api-key' => orders_key.plaintext_token } }
      let(:gift_card) { Spree::GiftCard.create!(amount: 10, store: store, code: 'secretcode1234') }

      before { order.update_column(:gift_card_id, gift_card.id) }

      it 'masks the gift card code' do
        subject

        expect(json_response['gift_card']['code']).to eq('**********1234')
        expect(response.body).not_to include('SECRETCODE1234')
      end

      it 'does not expand the customer or payments' do
        get :show, params: { id: order.prefixed_id, expand: 'customer,payments' }, as: :json

        expect(json_response).not_to have_key('customer')
        expect(json_response).not_to have_key('payments')
      end
    end

    it 'shows the full gift card code to a caller who can read gift cards' do
      order.update_column(:gift_card_id, Spree::GiftCard.create!(amount: 10, store: store, code: 'fullcode9999').id)

      subject

      expect(json_response['gift_card']['code']).to eq('FULLCODE9999')
    end
  end

  describe 'POST #create' do
    subject { post :create, params: create_params, as: :json }

    before { request.headers.merge!(headers) }

    let(:create_params) { { email: 'test@example.com' } }

    it 'creates a draft order' do
      expect { subject }.to change(Spree::Order, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['email']).to eq('test@example.com')
    end

    context 'with an item at quantity zero' do
      let(:variant) { spree_products(:lamp).default_variant }
      let(:create_params) { { email: 'test@example.com', items: [{ variant_id: variant.prefixed_id, quantity: 0 }] } }

      it 'refuses with 422 and creates nothing' do
        expect { subject }.not_to change(Spree::Order, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq('Quantity must be at least 1 (item 1)')
      end
    end

    it 'stamps created_by from the authenticated admin' do
      subject

      created_order = Spree::Order.find_by_prefix_id(json_response['id'])
      expect(created_order.created_by).to eq(admin_user)
    end

    # update permitted company_id from the start; create did not, so a draft
    # could not be opened for a business in one call.
    context 'with a company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:create_params) { { email: 'test@example.com', company_id: company.prefixed_id } }

      it 'attaches the company to the draft' do
        subject

        expect(response).to have_http_status(:created)
        expect(Spree::Order.find_by_prefix_id(json_response['id']).company).to eq(company)
      end

      it "404s on another store's company rather than confirming the id exists" do
        foreign = Spree::Company.create!(name: 'Acme Corp 2', store: spree_stores(:other))

        post :create, params: { email: 'test@example.com', company_id: foreign.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'with customer assignment via customer_id' do
      let(:customer) { spree_customers(:jane) }
      let(:create_params) { { customer_id: customer.prefixed_id } }

      it 'creates order assigned to the customer' do
        subject

        expect(response).to have_http_status(:created)
        created_order = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created_order.customer).to eq(customer)
      end
    end

    context "with another store's customer" do
      let(:create_params) do
        { customer_id: Spree.customer_class.create!(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          store: spree_stores(:other)
        ).prefixed_id }
      end

      it 'is not found' do
        subject

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'with customer assignment via customer_id' do
      let(:customer) { spree_customers(:jane) }
      let(:create_params) { { customer_id: customer.prefixed_id } }

      it 'creates order assigned to the customer' do
        subject

        expect(response).to have_http_status(:created)
        created_order = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created_order.customer).to eq(customer)
      end

      it 'refuses to attach a customer the principal is not allowed to see' do
        restricted = Spree::Ability.new(admin_user)
        restricted.cannot :show, Spree.customer_class, id: customer.id
        allow_any_instance_of(described_class).to receive(:current_ability).and_return(restricted)

        expect { subject }.not_to change(Spree::Order, :count)
        expect(response).to have_http_status(:not_found)
      end
    end

    context 'with inline items' do
      let(:variant) do
        Spree::Variant.create!(
          product: spree_products(:cap),
          sku: 'SKU-1',
          prices: [Spree::Price.new(variant: spree_variants(:shirt), currency: 'USD', amount: 19.99)]
        )
      end
      let(:create_params) do
        {
          email: 'test@example.com',
          items: [{ variant_id: variant.prefixed_id, quantity: 3 }]
        }
      end

      it 'creates the order with the line items' do
        subject

        expect(response).to have_http_status(:created)
        created = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created.line_items.count).to eq(1)
        expect(created.line_items.first.variant).to eq(variant)
        expect(created.line_items.first.quantity).to eq(3)
      end

      context 'carrying a negotiated price' do
        let(:create_params) do
          {
            email: 'test@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 10, price: '7.20' }]
          }
        end

        it 'creates the line at the negotiated price, stamped manual' do
          subject

          expect(response).to have_http_status(:created)
          created = Spree::Order.find_by_prefix_id(json_response['id'])
          line_item = created.line_items.sole
          expect(line_item.price).to eq(7.2)
          expect(line_item.price_source).to eq('manual')
        end
      end

      # A 422 whose message is blank leaves the dashboard with nothing to show.
      context 'carrying an unusable price' do
        let(:create_params) do
          {
            email: 'test@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1, price: '-1' }]
          }
        end

        it 'refuses with an actionable message' do
          expect { subject }.not_to change(Spree::Order, :count)

          expect(response).to have_http_status(:unprocessable_content)
          expect(response.body).to include('non-negative number')
        end
      end
    end

    context 'with items and shipping address (one-shot draft order)' do
      let(:country) { @default_country }
      let(:state)   { country.states.first }
      let!(:zone)   { Spree::Zone.create!(name: 'Zone 1') }
      let!(:shipping_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        ).tap do |sm|
          sm.calculator.preferred_amount = 5
          sm.calculator.save
        end
      end
      let!(:stock_location) { spree_stock_locations(:shop) }

      let(:product) { spree_products(:lamp) }
      let(:variant) { product.default_variant }

      let(:create_params) do
        {
          email: 'test@example.com',
          items: [{ variant_id: variant.prefixed_id, quantity: 2 }],
          shipping_address: {
            first_name: 'Jane', last_name: 'Doe',
            address1: '350 Fifth Avenue', city: 'New York',
            postal_code: '10118', phone: '555-555-0199',
            country_code: country.iso, state_code: state.abbr
          }
        }
      end

      it 'creates fulfillments and returns delivery_total in the response' do
        subject

        expect(response).to have_http_status(:created)
        created = Spree::Order.find_by_prefix_id(json_response['id'])

        expect(created.shipments).not_to be_empty
        expect(created.shipments.first.shipping_rates).not_to be_empty
        expect(created.shipments.first.selected_shipping_rate).to be_present
        expect(created.delivery_total).to eq(5)
        expect(created.total).to eq(created.item_total + created.delivery_total + created.adjustment_total)

        expect(json_response['delivery_total']).to eq('5.00')
        expect(json_response['total']).to eq(Spree::Money::Rounding.format(created.total, created.currency))
      end
    end

    context 'with use_customer_default_address' do
      let(:address) { spree_addresses(:home) }
      let(:customer) do
        Spree.customer_class.create!(
          email: 'customer2@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          bill_address: address,
          ship_address: address
        )
      end
      let(:create_params) do
        {
          customer_id: customer.prefixed_id,
          use_customer_default_address: true
        }
      end

      it 'copies the customer default addresses onto the order' do
        subject

        expect(response).to have_http_status(:created)
        created = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created.bill_address).to be_present
        expect(created.ship_address).to be_present
        expect(created.bill_address.address1).to eq(address.address1)
      end
    end

    # Naming a customer, or copying their addresses, reads them.
    context 'with a key that writes orders but cannot read customers' do
      let(:orders_key) do
        Spree::ApiKey.create!(
          name: 'API key 3',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_orders']
        )
      end
      let(:headers) { { 'x-spree-api-key' => orders_key.plaintext_token } }
      let(:customer) { spree_customers(:jane) }

      it 'refuses to attach a customer' do
        post :create, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']).to eq('required_permission' => 'read_customers')
      end

      it "refuses to copy a customer's default addresses" do
        post :create, params: { email: 'test@example.com', use_customer_default_address: true }, as: :json

        expect(response).to have_http_status(:forbidden)
      end

      it 'still creates a guest order' do
        post :create, params: { email: 'test@example.com' }, as: :json

        expect(response).to have_http_status(:created)
      end
    end

    context 'with metadata' do
      let(:create_params) do
        {
          email: 'test@example.com',
          metadata: { external_reference: 'subscription-12345', source: 'recurring' }
        }
      end

      it 'stores metadata on the order' do
        subject

        expect(response).to have_http_status(:created)
        created = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created.metadata['external_reference']).to eq('subscription-12345')
        expect(created.metadata['source']).to eq('recurring')
      end
    end

    context 'creates order with status draft' do
      it 'sets status to draft' do
        subject

        expect(response).to have_http_status(:created)
        created = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created.status).to eq('draft')
        expect(created.completed_at).to be_nil
      end
    end

    context 'with preferred_stock_location_id (routes to that location)' do
      let(:country) { @default_country }
      let(:state)   { country.states.first }
      let!(:zone)   { Spree::Zone.create!(name: 'Zone 2') }
      let!(:shipping_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 2',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        ).tap do |sm|
          sm.calculator.preferred_amount = 5
          sm.calculator.save
        end
      end

      let!(:default_location) do
        Spree::StockLocation.create!(name: 'NYC default', default: true, country_code: country.iso, state_code: state.abbr)
      end
      let!(:preferred_location) do
        Spree::StockLocation.create!(name: 'LA preferred', default: false, country_code: country.iso, state_code: state.abbr)
      end

      let(:variant) { spree_variants(:large_mug) }

      before do
        Spree::StockLocation.where.not(id: [default_location.id, preferred_location.id]).update_all(active: false)
        default_location.stock_level_or_create(variant).update!(count_on_hand: 10)
        preferred_location.stock_level_or_create(variant).update!(count_on_hand: 10)
      end

      let(:create_params) do
        {
          email: 'test@example.com',
          preferred_stock_location_id: preferred_location.prefixed_id,
          items: [{ variant_id: variant.prefixed_id, quantity: 2 }],
          shipping_address: {
            first_name: 'Jane', last_name: 'Doe',
            address1: '350 Fifth Avenue', city: 'New York',
            postal_code: '10118', phone: '555-555-0199',
            country_code: country.iso, state_code: state.abbr
          }
        }
      end

      it 'persists the preferred_stock_location association' do
        subject

        expect(response).to have_http_status(:created)
        created = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created.preferred_stock_location).to eq(preferred_location)
      end

      it 'exposes preferred_stock_location_id in the JSON response' do
        subject
        expect(json_response['preferred_stock_location_id']).to eq(preferred_location.prefixed_id)
      end

      it 'routes the resulting fulfillment to the preferred location, not the default' do
        subject

        created = Spree::Order.find_by_prefix_id(json_response['id'])
        expect(created.shipments).not_to be_empty
        expect(created.shipments.map(&:stock_location)).to all(eq(preferred_location))
        expect(created.shipments.map(&:stock_location)).not_to include(default_location)
      end

      context 'when the preferred location does not stock the variant' do
        before do
          preferred_location.stock_levels.where(variant_id: variant.id).destroy_all
        end

        it 'falls back to the default location instead of erroring' do
          subject

          expect(response).to have_http_status(:created)
          created = Spree::Order.find_by_prefix_id(json_response['id'])
          expect(created.preferred_stock_location).to eq(preferred_location)
          expect(created.shipments.map(&:stock_location)).to all(eq(default_location))
        end
      end

      context 'with an unknown preferred_stock_location_id' do
        let(:create_params) do
          {
            email: 'test@example.com',
            preferred_stock_location_id: 'sloc_doesnotexist'
          }
        end

        it 'returns a not-found error rather than silently dropping the preference' do
          expect { subject }.not_to change(Spree::Order, :count)
          expect(response).to have_http_status(:not_found)
        end
      end
    end
  end

  describe 'the buyer purchase order' do
    before { request.headers.merge!(headers) }

    it 'is set when staff key an order in' do
      post :create, params: { email: 'buyer@example.com', po_number: 'PO-4471' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['po_number']).to eq('PO-4471')
    end

    # A plain attribute write: the buyer forgot, and staff correct it. It is
    # not money, so it never routes through the order-change substrate.
    it 'is correctable after placement' do
      placed = spree_orders(:placed)

      patch :update, params: { id: placed.prefixed_id, po_number: 'PO-9001' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(placed.reload.po_number).to eq('PO-9001')
    end

    describe 'GET #po_document' do
      let(:order) { spree_orders(:empty) }

      before do
        order.po_document.attach(
          io: StringIO.new('%PDF-1.4 purchase order'),
          filename: 'po.pdf',
          content_type: 'application/pdf'
        )
      end

      # Streamed through the API, never a storage redirect, so admin auth runs
      # on every download. Exercised with a JWT alone — a full-scope secret key
      # in the shared headers would hide a missing ability mapping.
      it 'streams the document to an authorized admin' do
        get :po_document, params: { id: order.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(response.headers['Content-Disposition']).to include('po.pdf')
        expect(response.body).to include('purchase order')
      end

      it 'reports a validation error when the order has no document' do
        bare = spree_orders(:other_empty)

        get :po_document, params: { id: bare.prefixed_id }

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'PATCH #update' do
    subject { patch :update, params: { id: order.prefixed_id, email: 'updated@example.com' }, as: :json }

    before { request.headers.merge!(headers) }

    it 'updates the order' do
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['email']).to eq('updated@example.com')
    end

    # The admin order edit screen submits every row it shows in one request:
    # changed quantities as their new value, struck-out rows as zero.
    context 'with a whole edited order in one request' do
      let(:order) { spree_orders(:draft_pair) }
      let(:kept) { spree_line_items(:draft_pair_first) }
      let(:removed) { spree_line_items(:draft_pair_second) }

      it 'applies the quantity changes and the removals together' do
        patch :update, params: {
          id: order.prefixed_id,
          items: [
            { variant_id: kept.variant.prefixed_id, quantity: 3 },
            { variant_id: removed.variant.prefixed_id, quantity: 0 }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.line_items).to contain_exactly(kept)
        expect(kept.reload.quantity).to eq(3)
      end

      it 'applies none of the changes when one line is refused' do
        unavailable = spree_variants(:large_mug)
        unavailable.stock_levels.update_all(count_on_hand: 0, backorderable: false)

        patch :update, params: {
          id: order.prefixed_id,
          items: [
            { variant_id: kept.variant.prefixed_id, quantity: 3 },
            { variant_id: removed.variant.prefixed_id, quantity: 0 },
            { variant_id: unavailable.prefixed_id, quantity: 5 }
          ]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include('is not available')
        expect(order.reload.line_items).to contain_exactly(kept, removed)
        expect(kept.reload.quantity).to eq(1)
      end
    end

    # A placed order's lines change only through an order change, whichever
    # endpoint the edit arrives on.
    context 'with items on a placed order' do
      let(:order) { spree_orders(:placed) }
      let(:line_item) { order.line_items.first }

      def update_quantity
        patch :update, params: { id: order.prefixed_id, items: [{ variant_id: line_item.variant.prefixed_id, quantity: 2 }] }, as: :json
      end

      it 'applies the edit as a recorded order change' do
        update_quantity

        expect(response).to have_http_status(:ok)
        expect(line_item.reload.quantity).to eq(2)
        expect(order.order_changes.sole.actions.map(&:kind)).to eq(['update_item'])
      end

      it 'is refused while another change is open' do
        Spree::OrderChange.create!(order: order, status: 'requested')

        update_quantity

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq(I18n.t('spree.order_change_in_progress'))
        expect(line_item.reload.quantity).to eq(1)
      end
    end

    context 'with use_shipping' do
      let(:order) { spree_orders(:empty).tap { |order| order.update!(ship_address: spree_addresses(:home), bill_address: nil) } }

      it 'copies the shipping address to the billing address' do
        patch :update, params: { id: order.prefixed_id, use_shipping: true }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['shipping_eq_billing_address']).to be(true)
        expect(order.reload.bill_address).to eq(order.ship_address)
      end
    end

    # Staff assigning the business an order is for. A buyer with several
    # memberships names the node on their own cart; this is the back-office
    # equivalent.
    context 'assigning the business the order is for' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 3', store: store) }

      it 'sets the node and reports it' do
        patch :update, params: { id: order.prefixed_id, company_id: company.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['company_id']).to eq(company.prefixed_id)
        expect(json_response['company_name']).to eq(company.name)
        expect(order.reload.company).to eq(company)
      end

      # 404, not 422 — an existence answer for another tenant's id would be
      # an oracle, and the standard scope-fetch already gives not-found.
      it '404s a node belonging to another store' do
        elsewhere = Spree::Company.create!(name: 'Acme Corp 4', store: spree_stores(:other))

        patch :update, params: { id: order.prefixed_id, company_id: elsewhere.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(order.reload.company_id).to be_nil
      end

      it 'clears the node when passed nothing' do
        order.update!(company: company)

        patch :update, params: { id: order.prefixed_id, company_id: nil }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.company_id).to be_nil
      end
    end

    context 'with customer assignment via customer_id' do
      let(:customer) { spree_customers(:jane) }

      it 'assigns the customer' do
        patch :update, params: { id: order.prefixed_id, customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.customer).to eq(customer)
        expect(json_response['customer_id']).to eq(customer.prefixed_id)
      end
    end

    it 'refuses a customer id that does not decode on a guest order' do
      guest_order = Spree::Order.create!(store: store, email: 'guest@example.com')

      patch :update, params: { id: guest_order.prefixed_id, customer_id: 'invalid', customer_note: 'Ring twice' }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(guest_order.reload.customer_note).not_to eq('Ring twice')
    end

    context 'with customer reassignment via customer_id' do
      let(:original_customer) { spree_customers(:jane) }
      let(:new_customer) { spree_customers(:sam) }
      let!(:order) { spree_orders(:empty).tap { |order| order.update!(customer: original_customer) } }

      it 'reassigns to the new customer' do
        patch :update, params: { id: order.prefixed_id, customer_id: new_customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.customer).to eq(new_customer)
      end

      it 'detaches the customer, keeping the order email' do
        patch :update, params: { id: order.prefixed_id, customer_id: nil }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.customer).to be_nil
        expect(order.email).to be_present
      end

      it 'refuses a customer that does not exist' do
        patch :update, params: { id: order.prefixed_id, customer_id: 'cus_missing' }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(order.reload.customer).to eq(original_customer)
      end

      context 'with a key that writes orders but cannot read customers' do
        let(:orders_key) do
          Spree::ApiKey.create!(
            name: 'API key 4',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: ['write_orders']
          )
        end
        let(:headers) { { 'x-spree-api-key' => orders_key.plaintext_token } }

        it 'refuses to reassign the order' do
          patch :update, params: { id: order.prefixed_id, customer_id: new_customer.prefixed_id }, as: :json

          expect(response).to have_http_status(:forbidden)
          expect(order.reload.customer).to eq(original_customer)
        end

        it 'checks the customer again once the order is locked' do
          # Another request assigns a new customer between the first check and the lock.
          allow(controller).to receive(:with_order_lock).and_wrap_original do |original, &block|
            order.update_column(:customer_id, new_customer.id)
            original.call(&block)
          end

          patch :update, params: { id: order.prefixed_id, customer_id: original_customer.prefixed_id }, as: :json

          expect(response).to have_http_status(:forbidden)
          expect(order.reload.customer).to eq(new_customer)
        end

        it "accepts the order's own customer from staff who cannot see that customer" do
          restricted = Spree::Ability.new(admin_user)
          restricted.cannot :show, Spree.customer_class, id: original_customer.id
          allow_any_instance_of(described_class).to receive(:current_ability).and_return(restricted)

          patch :update, params: { id: order.prefixed_id, customer_id: original_customer.prefixed_id, customer_note: 'Ring twice' }, as: :json

          expect(response).to have_http_status(:ok)
          expect(order.reload.customer).to eq(original_customer)
        end

        it "accepts the order's own customer sent back unchanged" do
          patch :update, params: { id: order.prefixed_id, customer_id: original_customer.prefixed_id, customer_note: 'Ring twice' }, as: :json

          expect(response).to have_http_status(:ok)
          expect(order.reload.customer_note).to eq('Ring twice')
        end
      end
    end

    context 'with tags' do
      it 'sets tags on a previously untagged order' do
        patch :update, params: { id: order.prefixed_id, tags: ['VIP'] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.tag_list).to contain_exactly('VIP')
        expect(json_response['tags']).to contain_exactly('VIP')
      end

      it 'replaces existing tags' do
        order.update!(tag_list: ['old'])
        patch :update, params: { id: order.prefixed_id, tags: %w[new fresh] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.tag_list).to contain_exactly('new', 'fresh')
      end

      it 'clears tags when given an empty array' do
        order.update!(tag_list: ['old'])
        patch :update, params: { id: order.prefixed_id, tags: [] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.tag_list).to be_empty
      end

      it 'leaves tags untouched when key is omitted' do
        order.update!(tag_list: ['VIP'])
        patch :update, params: { id: order.prefixed_id, email: 'nochange@example.com' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.tag_list).to contain_exactly('VIP')
      end
    end

    # The path the dashboard's order-edit Save actually takes. A rejected batch
    # carries its reason on the Result, so without propagation this rendered a
    # 422 with an empty message and the form had nothing to display.
    context 'with an unusable price in the items batch' do
      let(:variant) { spree_variants(:large_mug) }

      it 'refuses with an actionable message' do
        patch :update, params: {
          id: order.prefixed_id,
          items: [{ variant_id: variant.prefixed_id, quantity: 1, price: '-1' }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include('non-negative number')
        expect(order.reload.line_items).to be_empty
      end
    end

    context 'moving a draft order to another market' do
      let!(:eur_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Europe',
          currency: 'EUR',
          default_locale: 'de',
          tax_inclusive: true,
          store: store,
          supported_locales: 'en'
        )
      end
      let!(:gbp_market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('IT')],
          name: 'United Kingdom',
          currency: 'GBP',
          default_locale: 'en',
          store: store
        )
      end
      let(:channel) { Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: store) }
      let!(:order) { spree_orders(:empty).tap { |order| order.update!(market: eur_market, channel: channel, currency: 'EUR', locale: 'en') } }

      it 'does not take market, channel or currency: they are fixed when the order is created' do
        patch :update, params: {
          id: order.prefixed_id, market_id: gbp_market.prefixed_id, channel_id: Spree::Channel.create!(
            name: 'Channel 3',
            code: 'channel-3',
            store: store
          ).prefixed_id,
          currency: 'GBP', customer_note: 'Leave at the door'
        }, as: :json

        expect(response).to have_http_status(:ok)
        order.reload
        expect([order.market, order.channel, order.currency]).to eq([eur_market, channel, 'EUR'])
        expect(order.customer_note).to eq('Leave at the door')
      end
    end

    context 'adding items to a draft order with a shipping address' do
      let(:country) { @default_country }
      let(:state)   { country.states.first }
      let!(:zone)   { Spree::Zone.create!(name: 'Zone 3') }
      let!(:shipping_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 3',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        ).tap do |sm|
          sm.calculator.preferred_amount = 5
          sm.calculator.save
        end
      end
      let!(:stock_location) { spree_stock_locations(:shop) }

      let(:product) { spree_products(:lamp) }
      let(:variant) { product.default_variant }
      let(:ship_address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '1 Lovely Street',
          city: 'New York',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          country_code: country.iso,
          state_code: state.abbr
        )
      end
      let!(:order) { spree_orders(:empty).tap { |order| order.update!(ship_address: ship_address) } }

      it 'creates fulfillments and rolls delivery_total into the response' do
        patch :update, params: {
          id: order.prefixed_id,
          items: [{ variant_id: variant.prefixed_id, quantity: 2 }]
        }, as: :json

        expect(response).to have_http_status(:ok)

        order.reload
        expect(order.line_items.find_by(variant: variant).quantity).to eq(2)
        expect(order.shipments).not_to be_empty
        expect(order.fulfillments.first.shipping_rates).not_to be_empty
        expect(order.fulfillments.first.selected_shipping_rate).to be_present
        expect(order.delivery_total).to eq(5)

        expect(json_response['delivery_total']).to eq('5.00')
        expect(json_response['total']).to eq(Spree::Money::Rounding.format(order.total, order.currency))
      end

      context 'when the order already has shipments' do
        before do
          # Seed initial shipments via the same Update path so they reflect
          # real Stock::Coordinator output.
          patch :update, params: {
            id: order.prefixed_id,
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }]
          }, as: :json
          order.reload
        end

        it 'rebuilds shipments when items change (old shipment IDs are gone)' do
          old_shipment_ids = order.shipments.map(&:id)
          expect(old_shipment_ids).not_to be_empty

          patch :update, params: {
            id: order.prefixed_id,
            items: [{ variant_id: variant.prefixed_id, quantity: 4 }]
          }, as: :json

          expect(response).to have_http_status(:ok)

          order.reload
          new_shipment_ids = order.shipments.map(&:id)
          expect(new_shipment_ids).not_to be_empty
          expect(new_shipment_ids & old_shipment_ids).to be_empty
          expect(order.fulfillments.first.inventory_units.sum(:quantity)).to eq(4)
        end
      end
    end
  end

  describe 'DELETE #destroy' do
    subject { delete :destroy, params: { id: order.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    it 'deletes a draft order' do
      subject
      expect(response).to have_http_status(:no_content)
    end

    context 'with completed order' do
      let!(:order) { spree_orders(:placed) }

      # Record-state eligibility lives on the model (Axis A/B split), so the
      # caller is authorized but the resource's state blocks the operation:
      # 422, matching every other `can_be_deleted?` guard.
      it 'returns 422 (completed orders cannot be deleted)' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(Spree::Order.find_by(id: order.id)).to be_present
      end
    end
  end

  describe 'PATCH #complete' do
    let!(:order) { spree_orders(:ready_to_ship) }

    before { request.headers.merge!(headers) }

    # Staff completing a draft place a sale like checkout does.
    it 'files the sale with the tax engine' do
      order.update_columns(status: 'draft', completed_at: nil)
      provider = instance_double(Spree::TaxProvider::Internal, estimate: nil, commit: nil)
      allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)

      patch :complete, params: { id: order.prefixed_id, payment_pending: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(order.reload).to be_placed
      expect(provider).to have_received(:commit).with(order)
    end

    it 'completes the order' do
      patch :complete, params: { id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(order.reload.completed_at).to be_present
    end

    it 'accepts payment_pending flag without re-processing payments' do
      patch :complete, params: { id: order.prefixed_id, payment_pending: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(order.reload.completed_at).to be_present
    end

    it 'passes notify_customer flag to the service' do
      service_double = instance_double(Spree::Orders::Complete)
      allow(Spree).to receive(:order_complete_workflow).and_return(service_double)
      expect(service_double).to receive(:call).with(
        hash_including(order: order, notify_customer: true)
      ).and_return(Spree::ServiceModule::Result.new(true, order, nil))

      patch :complete, params: { id: order.prefixed_id, notify_customer: true }, as: :json

      expect(response).to have_http_status(:ok)
    end

    it 'omits notify_customer when not given (service defaults to false)' do
      service_double = instance_double(Spree::Orders::Complete)
      allow(Spree).to receive(:order_complete_workflow).and_return(service_double)
      expect(service_double).to receive(:call) do |args|
        expect(args[:notify_customer]).to be_nil # service default kicks in (false)
        expect(args[:order]).to eq(order)
        Spree::ServiceModule::Result.new(true, order, nil)
      end

      patch :complete, params: { id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end

    context 'when the order cannot be completed' do
      let!(:order) { spree_orders(:draft) }

      it 'returns 422 with order_cannot_complete code and the underlying error message' do
        patch :complete, params: { id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        body = JSON.parse(response.body)
        expect(body['error']['code']).to eq('order_cannot_complete')
        expect(body['error']['message']).to include('No payment found')
      end

      it 'surfaces validation errors from the order' do
        service_double = instance_double(Spree::Orders::Complete)
        allow(Spree).to receive(:order_complete_workflow).and_return(service_double)
        allow(service_double).to receive(:call) do |args|
          args[:order].errors.add(:base, 'Custom failure reason')
          Spree::ServiceModule::Result.new(false, args[:order], 'service error')
        end

        patch :complete, params: { id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        body = JSON.parse(response.body)
        expect(body['error']['code']).to eq('order_cannot_complete')
        expect(body['error']['message']).to eq('Custom failure reason')
      end

      it 'falls back to the service error when the order has no errors' do
        service_double = instance_double(Spree::Orders::Complete)
        allow(Spree).to receive(:order_complete_workflow).and_return(service_double)
        allow(service_double).to receive(:call).and_return(
          Spree::ServiceModule::Result.new(false, order, 'Order is canceled')
        )

        patch :complete, params: { id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        body = JSON.parse(response.body)
        expect(body['error']['code']).to eq('order_cannot_complete')
        expect(body['error']['message']).to eq('Order is canceled')
      end
    end

    context 'when the draft has no items' do
      let!(:order) { Spree::Order.create!(store: store, email: 'test@example.com', status: 'draft') }

      it 'refuses with 422 and leaves the order a draft' do
        patch :complete, params: { id: order.prefixed_id, notify_customer: true }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('order_cannot_complete')
        expect(json_response['error']['message']).to eq('Add at least one item to the order')
        expect(order.reload).to be_draft
        expect(order.completed_at).to be_nil
      end
    end

    context 'when the draft ships but has no shipping address' do
      before { order.update_columns(status: 'draft', completed_at: nil, ship_address_id: nil) }

      it 'refuses with 422 and leaves the order a draft' do
        patch :complete, params: { id: order.prefixed_id, payment_pending: true }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('order_cannot_complete')
        expect(json_response['error']['message']).to eq('Shipping address is required')
        expect(order.reload).to be_draft
      end
    end

    # V-3876: the response commits whatever ran before the refusal.
    context 'when the payments fall short of the total' do
      let!(:order) do
        spree_orders(:draft)
      end
      let!(:payment) do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: order,
          payment_method: Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store),
          amount: order.total - 5,
          response_code: nil
        )
      end

      it 'refuses, naming the shortfall, and charges nothing' do
        patch :complete, params: { id: order.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to eq("The order's payments fall $5.00 short of what it owes at checkout.")
        expect(payment.reload).to be_checkout
        expect(order.reload.payment_total).to eq(0)
        expect(order).to be_draft
      end
    end

    # An order holding several sellers' goods divides on completion, so the
    # operator is answered with the purchase rather than one part of it.
    context 'when the order divides between sellers' do
      let(:seller) { spree_sellers(:northwind) }
      let(:other_seller) { spree_sellers(:lakeside) }
      let!(:order) do
        draft = spree_orders(:ready_to_ship_pair)
        draft.update_columns(status: 'draft', completed_at: nil, payment_status: nil)
        draft.line_items.reload.each_with_index do |line_item, index|
          assigned = index.zero? ? seller : other_seller
          line_item.variant.update!(seller: assigned)
          line_item.update_columns(seller_id: assigned.id)
        end
        draft.reload
      end

      it 'answers with the group and the orders it produced' do
        patch :complete, params: { id: order.prefixed_id, payment_pending: true }, as: :json

        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['id']).to start_with('ogrp_')
        expect(body['seller_count']).to eq(2)
        expect(body['orders'].map { |child| child['seller_id'] }).to all(be_present)
      end
    end

    context 'when the order holds one seller' do
      let(:seller) { spree_sellers(:northwind) }
      let!(:order) do
        draft = spree_orders(:ready_to_ship_pair)
        draft.update_columns(status: 'draft', completed_at: nil, payment_status: nil)
        draft.line_items.reload.each do |line_item|
          line_item.variant.update!(seller: seller)
          line_item.update_columns(seller_id: seller.id)
        end
        draft.reload
      end

      it 'answers with the order, carrying its seller' do
        patch :complete, params: { id: order.prefixed_id, payment_pending: true }, as: :json

        expect(response).to have_http_status(:ok)
        body = JSON.parse(response.body)
        expect(body['id']).to eq(order.prefixed_id)
        expect(body['seller_id']).to eq(seller.prefixed_id)
      end
    end
  end

  describe 'PATCH #cancel' do
    let!(:order) { spree_orders(:placed) }
    let(:params) { { id: order.prefixed_id } }

    subject { patch :cancel, params: params, as: :json }

    before { request.headers.merge!(headers) }

    it 'cancels the order' do
      subject

      expect(response).to have_http_status(:ok)
      expect(order.reload).to be_canceled
    end

    it 'leaves the reason unset when none is given' do
      subject

      expect(order.reload.cancel_reason).to be_nil
      expect(order.cancel_note).to be_nil
      expect(json_response['cancel_reason_id']).to be_nil
    end

    describe 'who it records as the canceler' do
      it 'names the signed-in admin on a JWT request' do
        subject

        expect(order.reload.canceler).to eq(admin_user)
        expect(order.canceler_type).to eq(Spree.admin_user_class.to_s)
        expect(json_response['canceler_id']).to eq(admin_user.prefixed_id)
        expect(json_response['canceler_type']).to eq('admin_user')
      end

      # The point of the conversion: before it, a key-authenticated cancel
      # recorded nobody at all.
      context 'when a secret API key made the call' do
        let(:headers) { api_key_headers }

        it 'names the key' do
          subject

          expect(order.reload.canceler).to eq(secret_api_key)
          expect(order.canceler_type).to eq('Spree::ApiKey')
          expect(json_response['canceler_id']).to eq(secret_api_key.prefixed_id)
          expect(json_response['canceler_type']).to eq('api_key')
        end
      end
    end

    context 'with a reason and note' do
      let(:reason) { Spree::OrderCancellationReason.create!(store: store, name: 'Out of stock') }
      let(:params) do
        { id: order.prefixed_id, cancel_reason_id: reason.prefixed_id, cancel_note: 'Supplier let us down' }
      end

      it 'stamps them on the order' do
        subject

        expect(response).to have_http_status(:ok)
        expect(order.reload.cancel_reason).to eq(reason)
        expect(order.cancel_note).to eq('Supplier let us down')
        expect(json_response['cancel_reason_id']).to eq(reason.prefixed_id)
        expect(json_response['cancel_reason_name']).to eq('Out of stock')
        expect(json_response['cancel_note']).to eq('Supplier let us down')
      end
    end

    context 'with refund_payments' do
      let!(:order) { spree_orders(:other_placed) }
      let(:params) { { id: order.prefixed_id, refund_payments: 'true' } }

      context 'with a key that may handle orders but not refund them' do
        let(:secret_api_key) do
          Spree::ApiKey.create!(
            name: 'API key 5',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: %w[write_orders]
          )
        end
        let(:headers) { api_key_headers }

        it 'refuses to cancel with a refund' do
          subject

          expect(response).to have_http_status(:forbidden)
          expect(json_response['error']['details']['required_permission']).to eq('write_refunds')
          expect(order.reload).not_to be_canceled
        end

        it 'still cancels without one' do
          patch :cancel, params: { id: order.prefixed_id }, as: :json

          expect(response).to have_http_status(:ok)
          expect(order.reload).to be_canceled
        end
      end

      it 'asks the workflow to refund what the order has been paid' do
        expect(Spree.order_cancel_workflow).to receive(:call)
          .with(hash_including(refund_payments: true, refund_amount: nil)).and_call_original

        subject

        expect(response).to have_http_status(:ok)
      end

      context 'capped by refund_amount' do
        let(:params) { { id: order.prefixed_id, refund_payments: 'true', refund_amount: '10.00' } }

        it 'passes the cap through' do
          expect(Spree.order_cancel_workflow).to receive(:call)
            .with(hash_including(refund_payments: true, refund_amount: '10.00')).and_call_original

          subject
        end

        # The gateway returns an ordinary order's payment in full, so a cap
        # cannot be honoured and is refused rather than quietly ignored.
        it 'refuses the cap on an order whose payment is not shared' do
          subject

          expect(response).to have_http_status(:unprocessable_content)
          expect(order.reload).not_to be_canceled
        end
      end
    end

    # Releasing the gateway's hold is automatic; handing back money already
    # taken is asked for, as it is on every other major platform.
    it 'does not refund unless asked' do
      expect(Spree.order_cancel_workflow).to receive(:call)
        .with(hash_including(refund_payments: false)).and_call_original

      subject
    end

    context 'with a reason belonging to another store' do
      let(:reason) { Spree::OrderCancellationReason.create!(name: 'Order Cancellation Reason 2', store: spree_stores(:other)) }
      let(:params) { { id: order.prefixed_id, cancel_reason_id: reason.prefixed_id } }

      it 'returns 404 and leaves the order untouched' do
        subject

        expect(response).to have_http_status(:not_found)
        expect(order.reload).not_to be_canceled
      end
    end

    context 'when notify_customer is not passed' do
      it 'asks the workflow not to notify the customer' do
        expect(Spree.order_cancel_workflow).to receive(:call).with(hash_including(notify_customer: false)).and_call_original

        subject
      end
    end

    context 'when notify_customer is truthy' do
      let(:params) { { id: order.prefixed_id, notify_customer: 'true' } }

      it 'asks the workflow to notify the customer' do
        expect(Spree.order_cancel_workflow).to receive(:call).with(hash_including(notify_customer: true)).and_call_original

        subject
      end
    end

    context 'when the order cannot be canceled' do
      before { allow_any_instance_of(Spree::Order).to receive(:allow_cancel?).and_return(false) }

      it 'returns 422 and leaves the order untouched' do
        subject

        expect(response).to have_http_status(:unprocessable_content)
        expect(order.reload).not_to be_canceled
      end
    end
  end

  describe 'PATCH #approve' do
    let!(:order) { spree_orders(:placed) }

    subject { patch :approve, params: { id: order.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    it 'approves the order' do
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['approved_at']).to be_present
    end
  end

  describe 'POST #resend_confirmation' do
    let!(:order) { spree_orders(:placed) }

    subject { post :resend_confirmation, params: { id: order.prefixed_id }, as: :json }

    before { request.headers.merge!(headers) }

    it 'returns the order' do
      subject

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(order.prefixed_id)
    end
  end
end
