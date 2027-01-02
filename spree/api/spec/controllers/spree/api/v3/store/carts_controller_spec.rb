require 'spec_helper'

class TestAddressWithLandmarkSerializer < ::Spree::Api::V3::AddressSerializer
  attribute :landmark do |address|
    "near #{address.address1}"
  end
end

RSpec.describe Spree::Api::V3::Store::CartsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  let(:cart) { Spree::Cart.find_by_prefix_id!(json_response['id']) }

  # Ten off every item, or +amount+ off; with +minimum+, only for a cart of that much.
  def create_promotion(amount: 10, minimum: nil, **attributes)
    Spree::Promotion.create!(store: store, name: 'Promo', starts_at: 1.hour.ago, **attributes).tap do |promotion|
      Spree::Promotion::Actions::CreateItemAdjustments.create!(
        promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: amount)
      )
      next unless minimum

      Spree::Promotion::Rules::ItemTotal.create!(
        promotion: promotion, preferred_operator_min: 'gte', preferred_operator_max: 'lte',
        preferred_amount_min: minimum, preferred_amount_max: minimum + 100
      )
    end
  end

  describe 'GET #index' do
    context 'with JWT authentication' do
      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      let!(:user_cart1) { spree_carts(:empty).tap { |cart| cart.update!(customer: user) } }
      let!(:user_cart2) { spree_carts(:other_empty).tap { |cart| cart.update!(customer: user) } }

      it 'returns the current users carts' do
        get :index

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].size).to eq(2)
        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to include(user_cart1.number, user_cart2.number)
      end

      it 'excludes completed carts — a signed-in customer never re-adopts a finished checkout' do
        user_cart2.update_columns(completed_at: Time.current)

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to eq([user_cart1.number])
      end

      it 'scopes carts to the request channel — other channels never leak into a surface' do
        wholesale = Spree::Channel.create!(name: 'Channel 1', store: store, code: 'wholesale')
        wholesale_cart = Spree::Cart.create!(currency: 'USD', customer: user, store: store, channel: wholesale)

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).not_to include(wholesale_cart.number)

        request.headers['X-Spree-Channel'] = 'wholesale'
        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to eq([wholesale_cart.number])
      end

      # The N+1 guard fails this if either check runs once per cart.
      it "checks a company's carts against its catalog and quantity rules together" do
        company = Spree::Company.create!(name: 'Acme', store: store)
        Spree::CompanyMembership.create!(company: company, customer: user)
        catalog = Spree::Catalog.create!(store: store, name: 'Acme', active: true, minimum_order_quantity: 50)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        Spree::CatalogProduct.create!(catalog: catalog, product: spree_products(:belt))
        carts = [spree_carts(:filled), spree_carts(:other_filled)]
        carts.each { |cart| cart.update!(customer: user, channel: store.default_channel, company: company) }

        get :index

        codes = json_response['data'].to_h { |cart| [cart['id'], cart['requirements'].pluck('code')] }
        expect(codes.values_at(*carts.map(&:prefixed_id))).to all(include('not_orderable', 'quantity_rule_violated'))
      end

      it 'returns carts ordered by updated_at desc' do
        user_cart1.update_column(:updated_at, 1.hour.ago)
        user_cart2.update_column(:updated_at, Time.current)

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to eq([user_cart2.number, user_cart1.number])
      end

      it 'returns pagination metadata' do
        get :index

        expect(json_response['meta']).to include('page', 'count', 'pages')
      end

      it 'returns cart-prefixed IDs' do
        get :index

        json_response['data'].each do |cart_json|
          expect(cart_json['id']).to start_with('cart_')
        end
      end

      it 'does not return other users carts' do
        other_user = spree_customers(:jane)
        Spree::Cart.create!(currency: 'USD', customer: other_user, store: store)

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to match_array([user_cart1.number, user_cart2.number])
      end

      it 'does not return guest carts' do
        Spree::Cart.create!(currency: 'USD', customer: nil, store: store)

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to match_array([user_cart1.number, user_cart2.number])
      end

      it 'does not return completed orders' do
        spree_orders(:placed).tap { |order| order.update!(customer: user) }

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to match_array([user_cart1.number, user_cart2.number])
      end

      it 'does not return carts from other stores' do
        other_store = spree_stores(:other)
        Spree::Cart.create!(
          currency: 'USD',
          customer: create_customer(email: 'customer1@example.com', store: other_store),
          store: other_store
        ).tap { |legacy| legacy.update_column(:customer_id, user.id) }

        get :index

        numbers = json_response['data'].map { |c| c['number'] }
        expect(numbers).to match_array([user_cart1.number, user_cart2.number])
      end
    end

    context 'without JWT authentication' do
      it 'returns unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'POST #create' do
    it 'creates the cart through the configured carts create service' do
      custom_service = Class.new(Spree::Carts::Create)
      allow(Spree).to receive(:carts_create_service).and_return(custom_service)
      expect(custom_service).to receive(:call).and_call_original

      post :create

      expect(response).to have_http_status(:created)
    end

    describe 'the agent behind the cart' do
      def name_agent
        request.headers['X-Spree-Agent-User-Agent'] = 'ExampleAgent/1.0'
        request.headers['X-Spree-Agent-Profile-Url'] = 'https://agent.example.com/profile'
        request.headers['X-Spree-Agent-Verified'] = 'true'
      end

      it 'records the agent a server-side key names in the X-Spree-Agent headers' do
        api_key.update!(server_side: true)
        name_agent

        post :create

        expect(response).to have_http_status(:created)
        expect(cart.agent_user_agent).to eq('ExampleAgent/1.0')
        expect(cart.agent_profile_url).to eq('https://agent.example.com/profile')
        expect(cart.agent_verified).to be(true)
        expect(cart.agent_handed_off_at).to be_nil
        expect(json_response['agent_name']).to eq('agent.example.com')
      end

      it 'ignores the X-Spree-Agent headers from a key that is not server-side' do
        name_agent

        post :create

        expect(response).to have_http_status(:created)
        expect([cart.agent_user_agent, cart.agent_profile_url, cart.agent_verified]).to eq([nil, nil, false])
      end

      it 'never takes the agent from the request body or metadata' do
        api_key.update!(server_side: true)
        request.headers['User-Agent'] = 'Browser/1.0'

        post :create, params: { agent_user_agent: 'ExampleAgent/1.0', agent_profile_url: 'https://evil.example.com',
                                agent_verified: true, metadata: { agent_profile_url: 'https://evil.example.com' } }, as: :json

        expect(response).to have_http_status(:created)
        expect([cart.agent_user_agent, cart.agent_profile_url, cart.agent_verified]).to eq([nil, nil, false])
      end
    end

    it "names the reason when the shipping address is outside the cart's market" do
      create_market(
        name: 'Europe',
        currency: 'EUR',
        default_locale: 'de',
        tax_inclusive: true,
        store: store,
        countries: [Spree::Country.by_iso('DE')]
      )

      post :create, params: {
        shipping_address: { first_name: 'Anna', last_name: 'Schmidt', address1: 'Unter den Linden 1', city: 'Berlin',
                            postal_code: '10117', country_code: 'DE', phone: '555-1234' }
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to include('Germany')
      expect(json_response['error']['details']).to include('code' => 'ship_address_outside_market')
    end

    it 'creates a new cart' do
      expect do
        post :create
      end.to change(Spree::Cart, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['number']).to be_present
      expect(json_response['current_step']).to eq('address')
    end

    it 'returns token for guest access' do
      post :create

      expect(json_response['token']).to be_present
    end

    it 'creates cart associated with current store' do
      post :create

      expect(cart.store_id).to eq(store.id)
    end

    it 'sets locale on the cart' do
      post :create

      expect(json_response['locale']).to be_present
      expect(cart.locale).to be_present
    end

    it 'sets market from Spree::Current on the cart' do
      market = create_market(countries: [Spree::Country.by_iso('FR')], name: 'Market 2', store: store)
      allow(Spree::Current).to receive(:market).and_return(market)

      post :create

      expect(response).to have_http_status(:created)
      expect(json_response['market_id']).to eq(market.prefixed_id)
      expect(json_response['market']).to include('name' => market.name, 'currency' => market.currency)
      expect(cart.market).to eq(market)
    end

    context 'with X-Spree-Channel header' do
      let!(:pos_channel) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }

      it 'attributes the cart to the requested channel' do
        request.headers['X-Spree-Channel'] = 'pos'

        post :create

        expect(response).to have_http_status(:created)
        expect(cart.channel).to eq(pos_channel)
      end

      it 'falls back to the store default channel when the header is absent' do
        post :create

        expect(cart.channel).to eq(store.default_channel)
      end
    end

    context 'with metadata' do
      it 'creates a cart with metadata' do
        post :create, params: { metadata: { 'source' => 'mobile_app', 'campaign' => 'summer_sale' } }

        expect(response).to have_http_status(:created)
        order = Spree::Cart.find_by_prefix_id!(json_response['id'])
        expect(order.metadata).to eq({ 'source' => 'mobile_app', 'campaign' => 'summer_sale' })
      end

      it 'does not return metadata in response' do
        post :create, params: { metadata: { 'source' => 'mobile_app' } }

        expect(response).to have_http_status(:created)
        expect(json_response).not_to have_key('metadata')
      end
    end

    context 'for authenticated user' do
      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      it 'creates a cart associated with user' do
        post :create

        expect(response).to have_http_status(:created)
        expect(cart.customer_id).to eq(user.id)
      end
    end

    context 'with line_items' do
      let(:product) { spree_products(:shirt) }
      let(:product2) { spree_products(:cap) }
      let(:variant) { create_variant(sku: 'SKU-1', product: product) }
      let(:variant2) { create_variant(sku: 'SKU-2', product: product2) }

      before do
        [variant, variant2].each do |v|
          v.stock_levels.first.update!(count_on_hand: 10)
        end
      end

      it 'creates a cart with line items' do
        post :create, params: {
          items: [
            { variant_id: variant.prefixed_id, quantity: 2 },
            { variant_id: variant2.prefixed_id, quantity: 1 }
          ]
        }

        expect(response).to have_http_status(:created)
        order = Spree::Cart.find_by_prefix_id!(json_response['id'])
        expect(order.line_items.count).to eq(2)
        expect(order.line_items.find_by(variant: variant).quantity).to eq(2)
        expect(order.line_items.find_by(variant: variant2).quantity).to eq(1)
      end

      it 'returns line items in response' do
        post :create, params: {
          items: [{ variant_id: variant.prefixed_id, quantity: 3 }]
        }

        expect(response).to have_http_status(:created)
        expect(json_response['items'].size).to eq(1)
        expect(json_response['items'].first['quantity']).to eq(3)
      end

      it 'defaults quantity to 1 when not specified' do
        post :create, params: {
          items: [{ variant_id: variant.prefixed_id }]
        }

        expect(response).to have_http_status(:created)
        expect(cart.line_items.first.quantity).to eq(1)
      end

      it 'returns variant_not_found for invalid variant_id' do
        post :create, params: {
          items: [{ variant_id: 'variant_doesnotexist', quantity: 1 }]
        }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('variant_not_found')
        expect(json_response['error']['message']).to eq('Variant not found')
      end

      it "refuses an item outside the buyer's catalogs" do
        company = Spree::Company.create!(name: 'Acme Corp 1', store: store)
        catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
        Spree::CatalogProduct.create!(catalog: catalog, product: product2)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        Spree::CompanyMembership.create!(company: company, customer: user)
        request.headers['Authorization'] = "Bearer #{jwt_token}"

        post :create, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] }

        expect(response).to have_http_status(:not_found)
        expect(Spree::LineItem.where(variant: variant)).to be_empty
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        post :create

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_token')
        expect(json_response['error']['message']).to be_present
      end
    end
  end

  describe 'GET #show' do
    context 'with x-spree-token header' do
      let(:cart) { spree_carts(:filled) }

      before { request.headers['x-spree-token'] = cart.token }

      it 'returns the cart' do
        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['number']).to eq(cart.number)
        expect(json_response['current_step']).to eq('address')
      end

      it 'returns cart with line items' do
        get :show, params: { id: cart.prefixed_id }

        expect(json_response['items']).to be_present
        expect(json_response['items'].size).to eq(cart.items.count)
      end

      it 'returns cart token in response' do
        get :show, params: { id: cart.prefixed_id }

        expect(json_response['token']).to eq(cart.token)
      end

      it 'says whether the shopper must sign in to complete the cart' do
        cart.update!(channel: store.default_channel)

        get :show, params: { id: cart.prefixed_id }
        expect(json_response['sign_in_required']).to be(false)

        store.default_channel.update!(preferred_guest_checkout: false)

        get :show, params: { id: cart.prefixed_id }
        expect(json_response['sign_in_required']).to be(true)
      end

      it 'says whether a payment was accepted that has not become an order yet' do
        payment_session = Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_1', status: 'pending', currency: cart.currency, cart: cart, amount: cart.total,
          payment_method: Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store)
        )

        get :show, params: { id: cart.prefixed_id }
        expect(json_response['payment_in_progress']).to be(false)

        payment_session.process

        get :show, params: { id: cart.prefixed_id }
        expect(json_response['payment_in_progress']).to be(true)
      end

      it 'still reads a cart whose payment session belongs to an uninstalled provider' do
        payment_session = Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_1', status: 'processing', currency: cart.currency, cart: cart, amount: cart.total,
          payment_method: Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store)
        )
        payment_session.update_column(:type, 'Uninstalled::PaymentSession')

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['payment_in_progress']).to be(true)
      end

      it 'returns only the requested fields, the id, expanded associations, the token and warnings' do
        get :show, params: { id: cart.prefixed_id, fields: 'total', expand: 'items' }

        expect(response).to have_http_status(:ok)
        expect(json_response.keys).to contain_exactly('id', 'total', 'items', 'token', 'warnings')
        expect(json_response['token']).to eq(cart.token)
      end

      it 'returns not found for invalid id' do
        get :show, params: { id: 'cart_invalid' }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for completed order' do
        completed_order = spree_orders(:placed)
        get :show, params: { id: completed_order.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for other store cart' do
        other_store = spree_stores(:other)
        other_cart = spree_carts(:other_filled).tap { |cart| cart.update_columns(store_id: other_store.id) }
        request.headers['x-spree-token'] = other_cart.token
        get :show, params: { id: other_cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'with JWT authentication' do
      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      let!(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }

      it 'returns the users cart' do
        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['number']).to eq(cart.number)
      end

      it 'returns forbidden when cart belongs to another user' do
        other_user = spree_customers(:jane)
        other_cart = spree_carts(:other_filled).tap { |cart| cart.update!(customer: other_user) }

        get :show, params: { id: other_cart.prefixed_id }

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with a completed cart' do
      let(:cart) { spree_carts(:filled) }

      before do
        cart.update_columns(completed_at: Time.current)
        request.headers['x-spree-token'] = cart.token
      end

      # The storefront contract: a completed cart is not a cart anymore —
      # 404 tells the client to drop its stale cart cookie.
      it 'returns not found' do
        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'without authentication' do
      it 'returns not found for nonexistent cart' do
        get :show, params: { id: 'cart_nonexistent' }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        get :show, params: { id: 'cart_anything' }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_token')
      end
    end

    context 'response structure' do
      let(:cart) { spree_carts(:filled) }

      before { request.headers['x-spree-token'] = cart.token }

      it 'returns expected cart attributes' do
        get :show, params: { id: cart.prefixed_id }

        expect(json_response).to include(
          'id',
          'number',
          'current_step',
          'completed_steps',
          'requirements',
          'token',
          'currency',
          'total_quantity',
          'item_total',
          'display_item_total',
          'total',
          'display_total'
        )
        expect(json_response).not_to have_key('state')
        expect(json_response).not_to have_key('checkout_steps')
        expect(json_response).not_to have_key('state_lock_version')
      end

      it 'returns line item attributes' do
        get :show, params: { id: cart.prefixed_id }

        line_item = json_response['items'].first
        expect(line_item).to include(
          'id',
          'variant_id',
          'quantity',
          'name',
          'price',
          'display_price',
          'total',
          'display_total'
        )
      end
    end

    context 'warnings' do
      let(:cart) { spree_carts(:filled) }

      before { request.headers['x-spree-token'] = cart.token }

      it 'returns empty warnings array when cart is valid' do
        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['warnings']).to eq([])
      end

      it 'returns warnings when a line item is out of stock' do
        cart.line_items.first.variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['warnings']).to be_an(Array)
        expect(json_response['warnings'].length).to eq(1)

        warning = json_response['warnings'].first
        expect(warning['code']).to eq('line_item_removed')
        expect(warning['message']).to be_present
        expect(warning['variant_id']).to start_with('variant_')
        expect(warning['line_item_id']).to start_with('li_')
      end

      it 'returns warnings when a product is discontinued' do
        cart.line_items.first.product.update_columns(status: 'discontinued')

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['warnings'].length).to eq(1)
        expect(json_response['warnings'].first['code']).to eq('line_item_removed')
      end

      it 'removes the line item when returning a warning' do
        cart.line_items.first.variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
        original_item_count = cart.line_items.count

        get :show, params: { id: cart.prefixed_id }

        expect(json_response['items'].length).to eq(original_item_count - 1)
      end

      it 'drops a batch coupon code another cart has taken, with a warning' do
        promotion = create_promotion(multi_codes: true, number_of_codes: 1, kind: :coupon_code)
        coupon_code = promotion.coupon_codes.first
        coupon_code.update!(cart: spree_carts(:empty))
        cart.update_columns(coupon_code: coupon_code.code)

        get :show, params: { id: cart.prefixed_id }

        expect(json_response['coupon_code']).to be_nil
        expect(json_response['warnings']).to contain_exactly(
          'code' => 'coupon_code_unavailable', 'message' => I18n.t('spree.coupon_code_unavailable')
        )
      end
    end

    context 'auto-advance' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }
      let(:country) { Spree::Country.by_iso('US') }
      let!(:us_state) { Spree::State.resolve(country.iso, 'NY') }
      let!(:zone) { Spree::Zone.create!(name: 'Zone 1') }
      let!(:shipping_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        )
      end

      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      it 'generates shipments when address is present but shipments are empty' do
        address = create_address(
          address1: '1 Lovely Street',
          owner: user,
          country_code: country.iso,
          state_code: us_state.abbr
        )
        cart.update!(email: 'customer@example.com', ship_address: address)
        cart.fulfillments.delete_all
        cart.reload

        expect(cart.fulfillments).to be_empty

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['fulfillments']).to be_present
      end

      it 'advances through the configured checkout advance service' do
        address = create_address(
          address1: '2 Lovely Street',
          owner: user,
          country_code: country.iso,
          state_code: us_state.abbr
        )
        cart.update!(email: 'customer@example.com', ship_address: address)
        cart.fulfillments.delete_all
        custom_service = Class.new(Spree::Checkout::Advance)
        allow(Spree).to receive(:checkout_advance_service).and_return(custom_service)
        expect(custom_service).to receive(:call).with(order: cart).and_call_original

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
      end

      it 'surfaces a delivery_unavailable warning when the cart cannot be delivered' do
        address = create_address(
          address1: '3 Lovely Street',
          owner: user,
          country_code: country.iso,
          state_code: us_state.abbr
        )
        cart.update!(email: 'customer@example.com', ship_address: address)
        cart.fulfillments.delete_all
        # Give the products a fulfillment type no delivery method serves.
        unserved_profile = Spree::DeliveryProfiles::Shipping.create!(store: store, name: "Unserved #{SecureRandom.hex(4)}")
        cart.line_items.each { |line_item| line_item.variant.product.update!(delivery_profile: unserved_profile) }
        cart.reload

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['fulfillments']).to be_empty
        expect(json_response['warnings'].map { |warning| warning['code'] }).to include('delivery_unavailable')
        # The field keeps its 5.6 name until 6.5, so 5.6 storefronts still match it.
        expect(json_response['requirements']).to include(
          a_hash_including('step' => 'delivery', 'field' => 'shipping_method', 'code' => 'delivery_method_required')
        )
      end

      it 'does not advance when no address is set' do
        cart.update!(ship_address: nil)
        cart.fulfillments.delete_all
        cart.reload

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['fulfillments']).to be_empty
      end
    end

    context 'when a delivery method changed after the delivery options were quoted' do
      let(:country) { Spree::Country.by_iso('US') }
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(email: 'buyer@example.com') } }
      before { Spree::DeliveryMethod.where(name: %w[UPS FedEx DHL]).delete_all }

      let!(:standard) { create_delivery_method('Standard', 5) }
      let!(:express) { create_delivery_method('Express', 15, storefront_visible: false) }

      def create_delivery_method(name, amount, **attributes)
        Spree::DeliveryMethod.create!(
          name: name, store: store, calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: amount), **attributes
        )
      end

      def offered_rates
        json_response['fulfillments'].flat_map { |fulfillment| fulfillment['delivery_rates'] }.map { |rate| [rate['name'], rate['cost']] }
      end

      def selected_rate_name
        json_response['fulfillments'].flat_map { |fulfillment| fulfillment['delivery_rates'] }.find { |rate| rate['selected'] }['name']
      end

      before do
        request.headers['x-spree-token'] = cart.token
        cart.update!(ship_address: create_address(
          address1: '4 Lovely Street',
          country_code: country.iso,
          state_code: country.states.first.abbr
        ))
        cart.recalculate_for_address_change!
        quoted_a_while_ago
      end

      # Backdated rather than travelled: only the order of the two moments matters.
      def quoted_a_while_ago
        Spree::DeliveryMethod.with_deleted.update_all(updated_at: 2.hours.ago)
        Spree::DeliveryRate.where(fulfillment: cart.fulfillments).update_all(created_at: 1.hour.ago)
      end

      it 'offers a method made visible again' do
        get :show, params: { id: cart.prefixed_id }
        expect(offered_rates).to contain_exactly(['Standard', '5.00'])

        express.update!(tracking_url: 'https://tracking.example.com/:tracking')
        express.update!(storefront_visible: true)

        get :show, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(offered_rates).to contain_exactly(['Standard', '5.00'], ['Express', '15.00'])
        expect(selected_rate_name).to eq('Standard')
      end

      it 'moves the selection off a chosen method that was hidden, and reprices the delivery' do
        express.update!(storefront_visible: true)
        cart.refresh_stale_delivery_rates!
        fulfillment = cart.fulfillments.reload.first
        fulfillment.selected_delivery_rate_id = fulfillment.delivery_rates.find_by!(delivery_method: express).id
        quoted_a_while_ago

        express.update!(storefront_visible: false)

        get :show, params: { id: cart.prefixed_id }

        expect(offered_rates).to contain_exactly(['Standard', '5.00'])
        expect(selected_rate_name).to eq('Standard')
        expect(json_response['delivery_total']).to eq('5.00')
        expect(json_response['warnings'].pluck('code')).to eq(['delivery_option_changed'])
      end

      it 'leaves delivery options alone when no delivery method changed' do
        expect_any_instance_of(Spree::Cart).not_to receive(:rebuild_fulfillments!)

        get :show, params: { id: cart.prefixed_id }

        expect(offered_rates).to contain_exactly(['Standard', '5.00'])
      end
    end

    context 'with a custom address serializer' do
      let(:cart) { spree_carts(:filled) }

      before { request.headers['x-spree-token'] = cart.token }

      around do |example|
        # Force the cart serializer to load before swapping the dependency, mirroring
        # the real-world boot order where serializers are loaded before a host app's
        # initializer overrides Spree.api.address_serializer. Without lazy resolution
        # the eager `resource:` binding would have already captured the default class.
        Spree::Api::V3::CartSerializer
        original = Spree.api.address_serializer
        Spree.api.address_serializer = TestAddressWithLandmarkSerializer
        example.run
        Spree.api.address_serializer = original
      end

      it 'serializes the billing address with the configured serializer' do
        cart.update!(bill_address: spree_addresses(:home))
        get :show, params: { id: cart.prefixed_id, expand: 'billing_address' }

        expect(response).to have_http_status(:ok)
        address_json = json_response['billing_address']
        expect(address_json['address1']).to eq(cart.bill_address.address1)
        expect(address_json['landmark']).to eq("near #{cart.bill_address.address1}")
      end
    end
  end

  # A request authorized with a token that the buyer then replaces, from a
  # checkout link, must not learn the new token or write with the old one.
  describe 'a token replaced after the request was authorized' do
    let!(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: nil) } }

    before { request.headers['x-spree-token'] = cart.token }

    def replace_token
      Spree::Cart.where(id: cart.id).update_all(token: 'replaced-token')
    end

    it 'does not show the new token' do
      allow_any_instance_of(Spree::Cart).to receive(:completion_claimed?) { replace_token || true }

      get :show, params: { id: cart.prefixed_id }

      expect(response).not_to have_http_status(:ok)
      expect(response.body).not_to include('replaced-token')
    end

    it 'does not show the new token after the stock sweep reloads the cart' do
      allow_any_instance_of(Spree::Cart).to receive(:remove_out_of_stock_items!) do |swept|
        replace_token
        swept.reload
      end

      get :show, params: { id: cart.prefixed_id }

      expect(response).not_to have_http_status(:ok)
      expect(response.body).not_to include('replaced-token')
    end

    it 'does not write to the cart' do
      allow(controller).to receive(:authorize_address_book_access!) { replace_token }

      patch :update, params: { id: cart.prefixed_id, email: 'stale@example.com' }, as: :json

      expect(response).not_to have_http_status(:ok)
      expect(response.body).not_to include('replaced-token')
      expect(cart.reload.email).not_to eq('stale@example.com')
    end
  end

  describe 'PATCH #update' do
    let!(:order) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }
    let(:country) { Spree::Country.by_iso('US') }
    let!(:us_state) { Spree::State.resolve(country.iso, 'NY') }
    let!(:zone) { Spree::Zone.create!(name: 'Zone 2') }
    let!(:shipping_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 2',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    end

    before do
      request.headers['Authorization'] = "Bearer #{jwt_token}"
    end

    describe 'changing the company the cart is for' do
      let(:company) { Spree::Company.create!(name: 'Acme', store: store) }

      before do
        Spree::CompanyMembership.create!(company: company, customer: user)
        catalog = Spree::Catalog.create!(store: store, name: 'Acme', active: true)
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        price_list = Spree::PriceList.create!(store: store, catalog: catalog, name: 'Acme', status: 'active')
        Spree::Price.create!(variant: order.line_items.first.variant, price_list: price_list, currency: 'USD', amount: 7)
      end

      def choose_company
        patch :update, params: { id: order.prefixed_id, company_id: company.prefixed_id }, as: :json
      end

      it "answers with the company's prices and totals" do
        choose_company

        expect(response).to have_http_status(:ok)
        expect(json_response['company_id']).to eq(company.prefixed_id)
        expect(json_response['items'].pluck('price')).to eq(['7.00'])
        expect(json_response['item_total']).to eq('7.00')
      end

      it 'says at once which items the company cannot buy as they stand, until the buyer switches back' do
        # A buyer with one company always buys for it.
        Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Globex', store: store), customer: user)
        item = order.line_items.first
        catalog = company.reload.catalogs.first
        catalog.update!(minimum_order_quantity: 10)
        Spree::CatalogProduct.create!(catalog: catalog, product: spree_products(:belt))
        requirements = -> { json_response['requirements'].select { |entry| entry['line_item_id'] == item.prefixed_id }.pluck('code') }

        choose_company
        expect(requirements.call).to contain_exactly('not_orderable', 'quantity_rule_violated')

        patch :update, params: { id: order.prefixed_id, company_id: nil }, as: :json
        expect(requirements.call).to be_empty
      end

      # The request holds the cart's lock in a transaction of its own, so
      # these prove the refused change does not commit with it.
      it 'keeps the company and prices when tax cannot be calculated' do
        provider = instance_double(Spree::TaxProvider::Internal)
        allow(provider).to receive(:estimate).and_raise(Spree::Tax::ProviderUnavailable.new('outage'))
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)

        expect { choose_company }.not_to change { [order.reload.company_id, order.total, order.line_items.pluck(:price)] }

        expect(response).to have_http_status(:service_unavailable)
        expect(json_response['error']['code']).to eq('tax_provider_unavailable')
      end

      it 'answers a pricing outage with 503 so the client retries' do
        provider = Class.new(Spree::PricingProvider::Base) do
          def self.key = 'company_contract'
          def price_for(_context) = raise(Timeout::Error)
        end
        allow_any_instance_of(Spree::Store).to receive(:pricing_provider_instance).and_return(provider.new)

        expect { choose_company }.not_to change { [order.reload.company_id, order.total, order.line_items.pluck(:price)] }

        expect(response).to have_http_status(:service_unavailable)
        expect(json_response['error']['code']).to eq('provider_unavailable')
      end

      it 'keeps the company and prices when stock cannot be reserved' do
        order.update!(email: user.email)
        allow_any_instance_of(Spree::StockReservations::Reserve).to receive(:build_targets).
          and_raise(Spree::StockReservations::InsufficientStockError.new(nil, 'Stock cannot be reserved'))

        expect { choose_company }.not_to change { [order.reload.company_id, order.total, order.line_items.pluck(:price)] }

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    # Once a customer holds the cart its token no longer opens it: whoever
    # started the cart keeps the token after the customer adopts it. A caller
    # with the token and no sign-in is asked to sign in.
    context 'with only the guest token on a customer-owned cart' do
      before do
        request.headers['Authorization'] = nil
        request.headers['X-Spree-Token'] = order.token
      end

      it 'refuses to write an address' do
        expect do
          patch :update, params: {
            id: order.prefixed_id,
            shipping_address: { first_name: 'Mallory', last_name: 'Doe', address1: '1 Evil St', city: 'New York',
                                zipcode: '10001', phone: '555', country_code: 'US', state_code: 'NY' }
          }, as: :json
        end.not_to change(user.addresses, :count)

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end

      it 'refuses to change the cart itself' do
        patch :update, params: { id: order.prefixed_id, po_number: 'PO-4471' }, as: :json

        expect(response).to have_http_status(:unauthorized)
        expect(order.reload.po_number).to be_nil
      end

      it 'refuses another customer holding the token' do
        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(spree_customers(:jane))}"

        patch :update, params: { id: order.prefixed_id, po_number: 'PO-4471' }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'replacing the whole list of items' do
      let(:variant) { create_variant(sku: 'SKU-3', product: spree_products(:shirt)) }
      let(:kept) { order.line_items.first }

      before { Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, price: 10, cart: order, order: nil) }

      it 'removes every line the list leaves out, and adds and sets the others' do
        expect(order.line_items.reload.size).to eq(2)

        patch :update, params: {
          id: order.prefixed_id, replace_items: true,
          items: [{ variant_id: kept.variant.prefixed_id, quantity: 4 }, { variant_id: variant.prefixed_id, quantity: 1 }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.line_items.map { |line| [line.variant_id, line.quantity] }).to contain_exactly([kept.variant_id, 4], [variant.id, 1])
      end

      it 'empties the cart on an empty list' do
        patch :update, params: { id: order.prefixed_id, replace_items: true, items: [] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.line_items).to be_empty
      end

      it 'refuses to replace the items without a list' do
        patch :update, params: { id: order.prefixed_id, replace_items: true }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(order.reload.line_items).not_to be_empty
      end

      it 'only adds and sets lines without replace_items' do
        count = order.line_items.count

        patch :update, params: { id: order.prefixed_id, items: [{ variant_id: variant.prefixed_id, quantity: 1 }] }, as: :json

        expect(order.reload.line_items.count).to eq(count + 1)
      end
    end

    context 'choosing deliveries' do
      let(:fulfillment) { order.reload.fulfillments.first }
      let(:rate) { fulfillment.delivery_rates.find_by!(selected: false) }

      before do
        express = create_delivery_method(name: 'Express')
        order.update!(ship_address: spree_addresses(:home))
        order.rebuild_fulfillments!
        fulfillment.delivery_rates.find_or_create_by!(delivery_method: express) { |quote| quote.cost = 25 }
        order.recalculate_totals!
      end

      it 'selects the rate and answers with the new totals' do
        patch :update, params: {
          id: order.prefixed_id, fulfillments: [{ id: fulfillment.prefixed_id, selected_delivery_rate_id: rate.prefixed_id }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['fulfillments'].first['selected_delivery_rate_id']).to eq(rate.prefixed_id)
        expect(json_response['delivery_total'].to_d).to eq(rate.cost)
      end

      it 'refuses a rate the cart does not have' do
        patch :update, params: {
          id: order.prefixed_id, fulfillments: [{ id: fulfillment.prefixed_id, selected_delivery_rate_id: 'dr_unknown' }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']).to have_key('fulfillments')
      end
    end

    context 'replacing the whole list of discount codes' do
      let!(:save10) { create_promotion(code: 'SAVE10') }
      let!(:more5) { create_promotion(code: 'MORE5') }

      before do
        order.coupon_code = 'SAVE10'
        Spree::PromotionHandler::Coupon.new(order).apply
        order.save!
      end

      it 'takes off the codes the list leaves out and applies the new ones' do
        patch :update, params: { id: order.prefixed_id, discount_codes: ['more5'] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.discount_codes).to eq(['more5'])
        expect(json_response['discounts'].map { |discount| discount['code'].downcase }).to eq(['more5'])
      end

      it 'reports a code the store refuses, and applies the rest' do
        patch :update, params: { id: order.prefixed_id, discount_codes: %w[SAVE10 NOPE MORE5] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.discount_codes).to contain_exactly('save10', 'more5')
        expect(json_response['warnings']).to include(a_hash_including('code' => 'coupon_code_not_found', 'discount_code' => 'nope'))
      end

      it 'refuses more than ten codes' do
        patch :update, params: { id: order.prefixed_id, discount_codes: (1..11).map { |n| "CODE#{n}" } }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(order.reload.discount_codes).to eq(['save10'])
      end

      it 'takes every code off on an empty list' do
        patch :update, params: { id: order.prefixed_id, discount_codes: [] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.discount_codes).to be_empty
      end

      context 'with codes the cart does not qualify for yet' do
        let!(:big) do
          create_promotion(code: 'BIG', minimum: 100_000)
        end
        let!(:huge) do
          create_promotion(code: 'HUGE', minimum: 100_000)
        end

        it 'keeps a waiting code the list still names when it adds another' do
          patch :update, params: { id: order.prefixed_id, discount_codes: %w[SAVE10 BIG] }, as: :json
          patch :update, params: { id: order.prefixed_id, discount_codes: %w[BIG MORE5] }, as: :json

          expect(response).to have_http_status(:ok)
          expect(order.reload.discount_codes).to contain_exactly('big', 'more5')
          expect(json_response['warnings']).not_to include(a_hash_including('code' => 'discount_code_not_kept'))
        end

        it 'keeps a new waiting code listed before a code that applies' do
          patch :update, params: { id: order.prefixed_id, discount_codes: %w[BIG MORE5] }, as: :json

          expect(response).to have_http_status(:ok)
          expect(order.reload.discount_codes).to contain_exactly('big', 'more5')
          expect(json_response['warnings']).not_to include(a_hash_including('code' => 'discount_code_not_kept'))
        end

        it 'keeps the first waiting code listed and says which one it did not keep' do
          patch :update, params: { id: order.prefixed_id, discount_codes: %w[BIG HUGE] }, as: :json

          expect(response).to have_http_status(:ok)
          expect(order.reload.discount_codes).to eq(['big'])
          expect(json_response['warnings']).to include(a_hash_including('code' => 'discount_code_not_kept', 'discount_code' => 'huge'))
        end
      end
    end

    context 'with custom fields on items' do
      let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
      let(:variant) do
        create_variant(
          sku: 'SKU-4',
          product: spree_products(:shirt).tap { |product| product.update!(product_type: product_type) }
        )
      end
      let!(:engraving) do
        create_custom_field_definition(
          resource_type: 'Spree::LineItem',
          key: 'engraving',
          label: 'Engraving',
          storefront_writable: true,
          store: store,
          validations: { max: 12 }
        )
      end

      before { product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving) }

      it 'adds a line per set of values, and sets the quantity of the line holding the same values' do
        items = [
          { variant_id: variant.prefixed_id, quantity: 1, custom_fields: [{ key: 'custom.engraving', value: 'Anna' }] },
          { variant_id: variant.prefixed_id, quantity: 2, custom_fields: [{ key: 'custom.engraving', value: 'Ben' }] }
        ]
        patch :update, params: { id: order.prefixed_id, items: items }, as: :json
        patch :update, params: { id: order.prefixed_id, items: [items.first.merge(quantity: 3)] }, as: :json

        expect(response).to have_http_status(:ok)
        lines = order.reload.line_items.select { |line| line.variant_id == variant.id }.
                map { |line| [line.get_custom_field('custom.engraving').value, line.quantity] }
        expect(lines).to contain_exactly(['Anna', 3], ['Ben', 2])
      end

      it 'refuses the update over a refused value, keyed to its item' do
        items = [{ variant_id: variant.prefixed_id, custom_fields: [{ key: 'custom.engraving', value: 'A' * 13 }] }]
        patch :update, params: { id: order.prefixed_id, items: items }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']).to have_key('items[0].custom_fields.custom.engraving')
        expect(json_response['error']['message']).to include('Engraving is too long')
        expect(order.reload.line_items.map(&:variant_id)).not_to include(variant.id)
      end
    end

    context 'with custom fields' do
      let!(:delivery_date) do
        create_custom_field_definition(
          resource_type: 'Spree::Order',
          field_type: 'Spree::CustomFields::Date',
          key: 'delivery_date',
          label: 'Delivery date',
          store: store,
          namespace: 'checkout',
          storefront_writable: true
        )
      end
      let!(:gift_message) do
        create_custom_field_definition(
          resource_type: 'Spree::Order',
          label: 'Order Notes',
          store: store,
          namespace: 'checkout',
          key: 'gift_message',
          storefront_writable: true
        )
      end

      it 'writes the named fields, reads them back and leaves the others' do
        order.set_custom_field(gift_message, 'Happy birthday')

        patch :update, params: { id: order.prefixed_id, custom_fields: [{ key: 'checkout.delivery_date', value: '2026-10-12' }],
                                 expand: 'custom_fields' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['custom_fields']).to contain_exactly(
          a_hash_including('key' => 'checkout.delivery_date', 'value' => '2026-10-12', 'field_type' => 'date'),
          a_hash_including('key' => 'checkout.gift_message', 'value' => 'Happy birthday')
        )
      end

      # The storefront sends the shopper's language with every request.
      it 'stores what a shopper writes as the default-language value, whatever their language' do
        configure_supported_locales(store, %w[en fr])
        request.headers['x-spree-locale'] = 'fr'

        patch :update, params: { id: order.prefixed_id, custom_fields: [{ key: 'checkout.gift_message', value: 'Joyeux anniversaire' }],
                                 expand: 'custom_fields' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['custom_fields'].sole).to include('value' => 'Joyeux anniversaire')
        written = order.custom_fields.reload.sole
        expect(written[:value]).to eq('Joyeux anniversaire')
        expect(written.translations).to be_empty
      end

      it 'removes a field sent blank' do
        order.set_custom_field(gift_message, 'Happy birthday')

        patch :update, params: { id: order.prefixed_id, custom_fields: [{ key: 'checkout.gift_message', value: '' }] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(order.reload.custom_fields).to be_empty
      end

      it 'refuses a key shoppers cannot write, without creating a definition' do
        create_custom_field_definition(
          resource_type: 'Spree::Order',
          label: 'Order Notes',
          store: store,
          namespace: 'checkout',
          key: 'internal'
        )

        %w[checkout.internal checkout.unknown].each do |key|
          patch :update, params: { id: order.prefixed_id, custom_fields: [{ key: key, value: 'x' }] }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
        end
        expect(order.reload.custom_fields).to be_empty
        expect(Spree::CustomFieldDefinition.where(key: 'unknown')).to be_empty
      end

      it "refuses a value the field's rules do not allow" do
        patch :update, params: { id: order.prefixed_id, custom_fields: [{ key: 'checkout.delivery_date', value: 'next week' }] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details', 'custom_fields.checkout.delivery_date')).to eq(['must be a date in the YYYY-MM-DD format'])
        expect(order.reload.custom_fields).to be_empty
      end

      it 'writes nothing when a later value breaks its rules' do
        patch :update, params: { id: order.prefixed_id, customer_note: 'Leave at the door',
                                 custom_fields: [{ key: 'checkout.gift_message', value: 'Happy birthday' },
                                                 { key: 'checkout.delivery_date', value: 'next week' }] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details').keys).to eq(['custom_fields.checkout.delivery_date'])
        expect(order.reload.custom_fields).to be_empty
        expect(order.customer_note).to be_nil
      end

      it "names every refused field in one response, by its label and under the field's key" do
        delivery_date.update!(label: 'Delivery date')
        gift_message.update!(label: 'Gift message', validations: { max: 10 })

        patch :update, params: { id: order.prefixed_id,
                                 custom_fields: [{ key: 'checkout.delivery_date', value: 'next week' },
                                                 { key: 'checkout.gift_message', value: 'Happy birthday, Anna!' }] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']).to eq(
          'code' => 'validation_error',
          'message' => 'Delivery date must be a date in the YYYY-MM-DD format and Gift message is too long (maximum is 10 characters)',
          'details' => {
            'custom_fields.checkout.delivery_date' => ['must be a date in the YYYY-MM-DD format'],
            'custom_fields.checkout.gift_message' => ['is too long (maximum is 10 characters)']
          }
        )
        expect(order.reload.custom_fields).to be_empty
      end

      it 'reports a standard field and a custom field together' do
        patch :update, params: { id: order.prefixed_id, email: 'not-an-email',
                                 custom_fields: [{ key: 'checkout.delivery_date', value: 'next week' }] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details').keys).to contain_exactly('email', 'custom_fields.checkout.delivery_date')
      end

      it 'creates no cart when the fields are refused, and answers as an update does' do
        expect do
          post :create, params: { custom_fields: [{ key: 'checkout.unknown', value: 'x' }, { key: 'checkout.delivery_date', value: 'soon' }] },
                        as: :json
        end.not_to change(Spree::Cart, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'code')).to eq('validation_error')
        expect(json_response.dig('error', 'details')).to eq(
          'custom_fields[0].key' => ['is not a custom field you can fill in'],
          'custom_fields.checkout.delivery_date' => ['must be a date in the YYYY-MM-DD format']
        )
      end

      it 'lists a required field the cart lacks as a checkout requirement' do
        delivery_date.update!(validations: { required: true })

        get :show, params: { id: order.prefixed_id }

        expect(json_response['requirements']).to include(
          a_hash_including('field' => 'checkout.delivery_date', 'code' => 'custom_field_required')
        )
      end
    end

    it 'updates the cart through the configured carts update service' do
      custom_service = Class.new(Spree::Carts::Update)
      allow(Spree).to receive(:carts_update_service).and_return(custom_service)
      expect(custom_service).to receive(:call).with(hash_including(cart: order)).and_call_original

      patch :update, params: { id: order.prefixed_id, po_number: 'PO-4471' }

      expect(response).to have_http_status(:ok)
    end

    # The update rolls the address back itself, so the outage never reaches
    # the API's own tax handler; the endpoint still has to answer as it would.
    context 'when the tax engine fails on the new address' do
      let(:address) do
        create_address(address1: '5 Lovely Street', owner: user, country_code: country.iso, state_code: us_state.abbr)
      end

      def fail_tax_with(error)
        provider = instance_double(Spree::TaxProvider::Internal)
        allow(provider).to receive(:estimate).and_raise(error)
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)
      end

      it 'answers an outage with 503 so the client retries' do
        fail_tax_with(Spree::Tax::ProviderUnavailable.new('Failed to open TCP connection'))

        patch :update, params: { id: order.prefixed_id, shipping_address_id: address.prefixed_id }

        expect(response).to have_http_status(:service_unavailable)
        expect(json_response['error']['code']).to eq('tax_provider_unavailable')
        expect(json_response['error']['message']).not_to include('TCP')
      end

      it 'answers a refusal with 422 and what the engine said' do
        fail_tax_with(Spree::Tax::CalculationRefused.new('Zip is not valid for the state'))

        patch :update, params: { id: order.prefixed_id, shipping_address_id: address.prefixed_id }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('tax_calculation_refused')
        expect(json_response['error']['message']).to eq('Zip is not valid for the state')
      end
    end

    it "refuses a shipping address outside the cart's market" do
      germany = Spree::Country.by_iso('DE')
      create_market(
        name: 'Europe',
        currency: 'EUR',
        default_locale: 'de',
        tax_inclusive: true,
        store: store,
        countries: [germany]
      )

      patch :update, params: {
        id: order.prefixed_id,
        shipping_address: { first_name: 'Anna', last_name: 'Schmidt', address1: 'Unter den Linden 1', city: 'Berlin',
                            postal_code: '10117', country_code: 'DE', phone: '555-1234' }
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to include('Germany')
      expect(json_response['error']['details']).to include('code' => 'ship_address_outside_market')
      expect(order.reload.ship_address).to be_nil
    end

    # The request holds the cart's row lock, so the update runs inside a
    # transaction that still commits after the refusal.
    context 'when a refused shipping address was already written' do
      let(:german_address) do
        { first_name: 'Anna', last_name: 'Schmidt', address1: 'Unter den Linden 1', city: 'Berlin',
          postal_code: '10117', country_code: 'DE', phone: '555-1234' }
      end

      before do
        create_market(
          name: 'Europe',
          currency: 'EUR',
          default_locale: 'de',
          tax_inclusive: true,
          store: store,
          countries: [Spree::Country.by_iso('DE')]
        )
      end

      it "adds nothing to the customer's address book" do
        expect { patch :update, params: { id: order.prefixed_id, shipping_address: german_address }, as: :json }.
          not_to change(Spree::Address, :count)

        expect(response).to have_http_status(:unprocessable_content)
      end

      it "leaves a guest's address as it was" do
        us_address = create_address(address1: '6 Lovely Street', country_code: country.iso, state_code: us_state.abbr)
        guest_cart = spree_carts(:other_filled)
        guest_cart.update!(customer: nil, bill_address: nil, ship_address: us_address)
        request.headers['Authorization'] = nil
        request.headers['X-Spree-Token'] = guest_cart.token

        patch :update, params: { id: guest_cart.prefixed_id, shipping_address: german_address }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(guest_cart.reload.ship_address.country_code).to eq('US')
      end
    end

    it 'accepts shipping_address_id to use an existing address' do
      order.update!(email: 'customer@example.com')
      existing_address = user.addresses.first || create_address(
        address1: '7 Lovely Street',
        owner: user,
        country_code: country.iso,
        state_code: us_state.abbr
      )

      patch :update, params: { id: order.prefixed_id, shipping_address_id: existing_address.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(order.reload.ship_address_id).to eq(existing_address.id)
    end

    it 'accepts shipping_address_id from the company the cart is for' do
      company = Spree::Company.create!(name: 'Acme Corp 2', store: store)
      Spree::CompanyMembership.create!(company: company, customer: user)
      site = create_address(
        address1: '8 Lovely Street',
        label: 'Site 8',
        country_code: country.iso,
        state_code: us_state.abbr,
        owner: company,
        first_name: 'Dana',
        last_name: 'Reyes'
      )

      patch :update, params: {
        id: order.prefixed_id, company_id: company.prefixed_id, shipping_address_id: site.prefixed_id
      }

      expect(response).to have_http_status(:ok)
      expect(order.reload.ship_address_id).to eq(site.id)
    end

    context 'the buyer purchase order' do
      it 'persists the reference and reports it back' do
        patch :update, params: { id: order.prefixed_id, po_number: 'PO-4471' }

        expect(response).to have_http_status(:ok)
        expect(order.reload.po_number).to eq('PO-4471')
        expect(json_response['po_number']).to eq('PO-4471')
      end

      it 'clears the reference when the buyer blanks it' do
        order.update!(po_number: 'PO-4471')

        patch :update, params: { id: order.prefixed_id, po_number: '' }

        expect(response).to have_http_status(:ok)
        expect(order.reload.po_number).to be_nil
      end

      it 'reports whether the company demands one' do
        company = Spree::Company.create!(name: 'Acme Corp 3', store: store, po_number_required: true)
        Spree::CompanyMembership.create!(company: company, customer: user)

        patch :update, params: { id: order.prefixed_id, company_id: company.prefixed_id }

        expect(json_response['po_number_required']).to be(true)
      end

      it 'attaches a document from a signed blob id' do
        blob = ActiveStorage::Blob.create_and_upload!(
          io: StringIO.new('%PDF-1.4 purchase order'),
          filename: 'po.pdf',
          content_type: 'application/pdf',
          service_name: Spree.private_storage_service_name
        )

        patch :update, params: { id: order.prefixed_id, po_document_signed_id: blob.signed_id }

        expect(response).to have_http_status(:ok)
        expect(order.reload.po_document).to be_attached
        expect(json_response['po_document_filename']).to eq('po.pdf')
      end

      # A tampered id must not surface as a 500.
      it 'refuses a tampered signed id' do
        patch :update, params: { id: order.prefixed_id, po_document_signed_id: 'not-a-signed-id' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(order.reload.po_document).not_to be_attached
      end
    end

    context 'naming the company the purchase is for' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 4', store: store) }

      it 'persists a node the buyer has standing over' do
        Spree::CompanyMembership.create!(company: company, customer: user)

        patch :update, params: { id: order.prefixed_id, company_id: company.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(order.reload.company).to eq(company)
        expect(json_response['company_id']).to eq(company.prefixed_id)
        expect(json_response['company_name']).to eq(company.name)
      end

      it 'does not tell a node the buyer has no standing over from one that does not exist' do
        answers = [company.prefixed_id, Spree::Company.prefixed_id_for(0)].map do |id|
          patch :update, params: { id: order.prefixed_id, company_id: id }
          [response.status, json_response]
        end

        expect(answers.uniq.size).to eq(1)
        expect(response).to have_http_status(:not_found)
        expect(order.reload.company_id).to be_nil
      end

      it 'accepts a division below a company the buyer belongs to' do
        division = Spree::Company.create!(name: 'Acme North', store: store, parent: company)
        Spree::CompanyMembership.create!(company: company, customer: user)

        patch :update, params: { id: order.prefixed_id, company_id: division.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(order.reload.company).to eq(division)
      end

      it 'refuses a node whose role does not let the buyer buy' do
        viewer = Spree::CompanyRole.create!(company: company, name: 'Viewer', permissions: ['read_company_profile'])
        Spree::CompanyMembership.create!(company: company, customer: user, role: viewer)

        patch :update, params: { id: order.prefixed_id, company_id: company.prefixed_id }

        expect(response).to have_http_status(:unprocessable_content)
        expect(order.reload.company_id).to be_nil
      end

      # A guest holds only the cart token; company ids are not secrets, so a
      # token-authorized cart must not be able to claim one.
      it 'refuses a company on a guest cart' do
        guest_cart = spree_carts(:other_filled).tap { |cart| cart.update!(customer: nil) }
        request.headers['Authorization'] = nil
        request.headers['X-Spree-Token'] = guest_cart.token

        patch :update, params: { id: guest_cart.prefixed_id, company_id: company.prefixed_id }

        expect(response).to have_http_status(:not_found)
        expect(guest_cart.reload.company_id).to be_nil
      end

      it '404s a node of another store' do
        foreign = Spree::Company.create!(name: 'Acme Corp 5', store: spree_stores(:other))

        patch :update, params: { id: order.prefixed_id, company_id: foreign.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end

      it 'clears the node when passed nothing' do
        Spree::CompanyMembership.create!(company: company, customer: user)
        order.update!(company: company)

        patch :update, params: { id: order.prefixed_id, company_id: nil }

        expect(response).to have_http_status(:ok)
        expect(order.reload.company_id).to be_nil
      end
    end

    context 'selecting a pickup location' do
      let!(:pickup_location) { create_stock_location(name: 'Location 1', pickup_enabled: true, store: store) }

      it 'persists the choice and returns it as a prefixed id' do
        patch :update, params: { id: order.prefixed_id, preferred_stock_location_id: pickup_location.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(order.reload.preferred_stock_location).to eq(pickup_location)
        expect(json_response['preferred_stock_location_id']).to eq(pickup_location.prefixed_id)
      end

      it 'returns 404 for a location that is not pickup-enabled' do
        not_pickup = create_stock_location(name: 'Location 2', pickup_enabled: false, store: store)

        patch :update, params: { id: order.prefixed_id, preferred_stock_location_id: not_pickup.prefixed_id }

        expect(response).to have_http_status(:not_found)
        expect(order.reload.preferred_stock_location_id).to be_nil
      end
    end

    context 'when a line item cannot be delivered to the address' do
      let(:address) do
        user.addresses.first || create_address(
          address1: '9 Lovely Street',
          owner: user,
          country_code: country.iso,
          state_code: us_state.abbr
        )
      end
      let(:unserved_profile) { Spree::DeliveryProfiles::Shipping.create!(store: store, name: "Unserved #{SecureRandom.hex(4)}") }

      before do
        order.update!(email: 'customer@example.com')
        order.line_items.each { |line_item| line_item.variant.product.update!(delivery_profile: unserved_profile) }
      end

      it 'returns ok with a delivery_unavailable warning, an unmet delivery requirement, and no fulfillments' do
        patch :update, params: { id: order.prefixed_id, shipping_address_id: address.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['fulfillments']).to be_empty
        expect(json_response['warnings'].map { |warning| warning['code'] }).to include('delivery_unavailable')
        expect(json_response['requirements']).to include(
          a_hash_including('step' => 'delivery', 'code' => 'delivery_method_required')
        )
      end
    end

    context 'updating market' do
      let!(:market) { store.default_market }

      it 'updates the cart market' do
        patch :update, params: { id: order.prefixed_id, market_id: market.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['market_id']).to eq(market.prefixed_id)
        expect(json_response['market']).to include('name' => market.name)
        expect(order.reload.market).to eq(market)
      end

      it 'switches to a different market' do
        order.update!(market: market)

        de_country = Spree::Country.by_iso('DE')
        eu_market = create_market(
          name: 'Europe',
          currency: 'EUR',
          default_locale: 'de',
          tax_inclusive: true,
          store: store,
          countries: [de_country]
        )

        patch :update, params: { id: order.prefixed_id, market_id: eu_market.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['market_id']).to eq(eu_market.prefixed_id)
        expect(json_response['market']).to include('name' => eu_market.name, 'currency' => eu_market.currency)
        expect(order.reload.market).to eq(eu_market)
      end

      it 'returns not found for invalid market_id' do
        patch :update, params: { id: order.prefixed_id, market_id: 'mkt_invalid' }

        expect(response).to have_http_status(:not_found)
      end

      it 'auto-switches market when currency changes' do
        order.update!(market: market)

        de_country = Spree::Country.by_iso('DE')
        eu_market = create_market(
          name: 'Europe',
          currency: 'EUR',
          default_locale: 'de',
          tax_inclusive: true,
          store: store,
          countries: [de_country]
        )

        patch :update, params: { id: order.prefixed_id, currency: 'EUR' }

        expect(response).to have_http_status(:ok)
        expect(json_response['currency']).to eq('EUR')
        expect(json_response['market_id']).to eq(eu_market.prefixed_id)
      end

      it 'keeps the current market when no market exists for the currency' do
        order.update!(market: market)

        patch :update, params: { id: order.prefixed_id, currency: 'GBP' }

        # GBP is store-supported via the legacy column; without a GBP market
        # the cart keeps its current market.
        expect(response).to have_http_status(:ok)
        expect(json_response['currency']).to eq('GBP')
        expect(json_response['market_id']).to eq(market.prefixed_id)
      end
    end

    it 'auto-advances to payment after address submission' do
      order.update!(email: 'customer@example.com')
            order.reload
      

      patch :update, params: {
        id: order.prefixed_id,
        shipping_address: {
          first_name: 'John', last_name: 'Doe',
          address1: '123 Main St', city: 'New York',
          postal_code: '10001', country_code: 'US', state_code: 'NY',
          phone: '555-1234'
        }
      }

      expect(response).to have_http_status(:ok)
      expect(json_response['current_step']).to eq('payment')
    end

    context 'stock reservations' do
      let(:address_params) do
        {
          first_name: 'Buyer', last_name: 'McGee',
          address1: '1 Test St', city: 'New York',
          postal_code: '10001', country_code: 'US', state_code: 'NY',
          phone: '555-0100'
        }
      end

      before do
        order.line_items.first.variant.stock_levels.first.update!(backorderable: false)
        order.line_items.first.variant.stock_levels.first.set_count_on_hand(20)
      end

      it 'creates a reservation when the cart leaves the cart state' do
        expect {
          patch :update, params: { id: order.prefixed_id, email: 'customer@example.com', shipping_address: address_params }
        }.to change { Spree::StockReservation.for_order(order).count }.by_at_least(1)
      end

      it 'extends an existing reservation on subsequent in-checkout updates' do
        patch :update, params: { id: order.prefixed_id, email: 'customer@example.com', shipping_address: address_params }
        original_expiry = Spree::StockReservation.for_order(order).maximum(:expires_at)

        travel_to(2.minutes.from_now) do
          patch :update, params: { id: order.prefixed_id, customer_note: 'please ring bell' }
        end

        expect(Spree::StockReservation.for_order(order).maximum(:expires_at)).to be > original_expiry
      end

      context 'when stock_reservations_enabled is false' do
        before { stub_store_preferences(stock_reservations_enabled: false) }

        it 'does not create reservations' do
          order.update!(email: 'customer@example.com')

          expect {
            patch :update, params: { id: order.prefixed_id, shipping_address: address_params }
          }.not_to change { Spree::StockReservation.count }
        end
      end
    end
  end

  describe 'PATCH #associate' do
    let(:guest_cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: nil, email: 'guest@example.com') } }

    context 'with JWT authentication' do
      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      context 'with the guest cart token' do
        before { request.headers['x-spree-token'] = guest_cart.token }

        it 'associates guest cart with current user' do
          patch :associate, params: { id: guest_cart.prefixed_id }

          expect(response).to have_http_status(:ok)
          expect(guest_cart.reload.customer).to eq(user)
          expect(json_response['number']).to eq(guest_cart.number)
        end

        it 'updates cart email to users email' do
          patch :associate, params: { id: guest_cart.prefixed_id }

          expect(response).to have_http_status(:ok)
          expect(guest_cart.reload.email).to eq(user.email)
        end

        it 'sets user addresses on cart when user has addresses' do
          bill = create_address(address1: '10 Lovely Street', firstname: 'Bill')
          ship = create_address(address1: '11 Lovely Street', firstname: 'Ship')
          user.update!(bill_address: bill, ship_address: ship)

          patch :associate, params: { id: guest_cart.prefixed_id }

          expect(response).to have_http_status(:ok)
          guest_cart.reload
          expect(guest_cart.bill_address).to be_present
          expect(guest_cart.ship_address).to be_present
        end
      end

      it 'allows re-associating a cart already owned by current user with its token' do
        guest_cart.update!(customer: user)
        request.headers['x-spree-token'] = guest_cart.token

        patch :associate, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(guest_cart.reload.customer).to eq(user)
      end

      it 'forbids associating a cart without the cart token' do
        patch :associate, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['code']).to eq('access_denied')
        expect(guest_cart.reload.customer).to be_nil
      end

      it 'forbids associating an own cart without the cart token' do
        guest_cart.update!(customer: user)

        patch :associate, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:forbidden)
      end

      it 'forbids associating a cart with the wrong cart token' do
        request.headers['x-spree-token'] = 'not-the-real-token'

        patch :associate, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:forbidden)
        expect(guest_cart.reload.customer).to be_nil
      end

      it 'returns not found for invalid id' do
        patch :associate, params: { id: 'cart_invalid' }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for completed order' do
        completed_order = spree_orders(:placed).tap { |order| order.update!(customer: nil) }

        patch :associate, params: { id: completed_order.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found when cart belongs to another user' do
        other_user = spree_customers(:jane)
        other_user_cart = spree_carts(:other_filled).tap { |cart| cart.update!(customer: other_user) }

        patch :associate, params: { id: other_user_cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
        expect(other_user_cart.reload.customer).to eq(other_user) # unchanged
      end

      it 'returns not found for cart from other store' do
        other_store = spree_stores(:other)
        other_store_cart = spree_carts(:other_filled).tap { |cart| cart.update_columns(store_id: other_store.id) }

        patch :associate, params: { id: other_store_cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'without JWT authentication' do
      it 'returns unauthorized' do
        request.headers['x-spree-token'] = guest_cart.token

        patch :associate, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        patch :associate, params: { id: guest_cart.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'DELETE #destroy' do
    let(:cart) { spree_carts(:filled) }

    context 'with x-spree-token header' do
      before { request.headers['x-spree-token'] = cart.token }

      it 'deletes the cart' do
        delete :destroy, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:no_content)
      end

      it 'rejects deletion while completion holds a live claim' do
        cart.update_column(:completing_at, Time.current)

        expect { delete :destroy, params: { id: cart.prefixed_id } }.not_to change(Spree::Cart, :count)

        expect(response).to have_http_status(:conflict)
        expect(json_response['error']['code']).to eq('completion_in_progress')
        expect(cart.reload.completion_claimed?).to be(true)
      end

      it 'checks a claim acquired after deletion starts but before the cart lock' do
        cart_id = cart.id
        claim_acquired = false
        allow_any_instance_of(Spree::Cart).to receive(:with_lock).and_wrap_original do |original, *args, &block|
          if original.receiver.id == cart_id && !claim_acquired
            Spree::Cart.find(cart_id).update_column(:completing_at, Time.current)
            claim_acquired = true
          end
          original.call(*args, &block)
        end

        expect { delete :destroy, params: { id: cart.prefixed_id } }.not_to change(Spree::Cart, :count)

        expect(claim_acquired).to be(true)
        expect(response).to have_http_status(:conflict)
        expect(json_response['error']['code']).to eq('completion_in_progress')
        expect(cart.reload.completion_claimed?).to be(true)
      end

      it 'allows deletion after a completion claim expires' do
        cart.update_column(:completing_at, 1.hour.ago)

        expect { delete :destroy, params: { id: cart.prefixed_id } }.to change(Spree::Cart, :count).by(-1)

        expect(response).to have_http_status(:no_content)
      end

      it 'removes any stock reservations belonging to the cart' do
        line_item = cart.line_items.first
        line_item.variant.stock_levels.first.update!(backorderable: false)
        line_item.variant.stock_levels.first.set_count_on_hand(20)
        Spree::StockReservation.create!(
          stock_level: line_item.variant.stock_levels.first,
          line_item: line_item,
          cart: cart,
          quantity: line_item.quantity,
          expires_at: 5.minutes.from_now
        )

        expect { delete :destroy, params: { id: cart.prefixed_id } }
          .to change { Spree::StockReservation.where(cart_id: cart.id).count }.from(1).to(0)
      end
    end

    context 'with JWT authentication' do
      let!(:user_cart) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: user) } }

      before do
        request.headers['Authorization'] = "Bearer #{jwt_token}"
      end

      it 'deletes the users cart' do
        delete :destroy, params: { id: user_cart.prefixed_id }

        expect(response).to have_http_status(:no_content)
      end
    end
  end

  describe 'POST #complete' do
    let(:order) do
      cart = spree_carts(:filled).tap { |cart| cart.update!(customer: user) }
      cart.update!(email: user.email, ship_address: spree_addresses(:home), bill_address: spree_addresses(:office))
      cart.rebuild_fulfillments!
      cart.set_fulfillments_cost
      cart
    end

    before do
      request.headers['Authorization'] = "Bearer #{jwt_token}"
      if Spree::DeliveryMethod.none?
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 3',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        )
      end
    end

    it 'completes the checkout' do
      create_payment(
        source: spree_credit_cards(:ready_to_ship).tap { |card| card.number = '4111111111111111' },
        response_code: 'BGS-1',
        cart: order,
        amount: order.reload.total
      ).tap(&:create_payment_profile)

      post :complete, params: { id: order.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(order.reload.completed_at).to be_present
      expect(order.order).to be_present
    end

    it 'releases stock reservations on successful completion' do
      create_payment(
        source: spree_credit_cards(:ready_to_ship).tap { |card| card.number = '4111111111111111' },
        response_code: 'BGS-2',
        cart: order,
        amount: order.reload.total
      ).tap(&:create_payment_profile)
      line_item = order.line_items.first
      line_item.variant.stock_levels.first.update!(backorderable: false)
      line_item.variant.stock_levels.first.set_count_on_hand(20)
      Spree::StockReservation.create!(
        stock_level: line_item.variant.stock_levels.first,
        line_item: line_item,
        cart: order,
        quantity: line_item.quantity,
        expires_at: 5.minutes.from_now
      )

      expect { post :complete, params: { id: order.prefixed_id } }
        .to change { Spree::StockReservation.for_order(order).count }.from(1).to(0)
    end

    # The workflow refuses the sale itself rather than letting the tax error
    # escape, so the endpoint maps its codes to the statuses the API's own tax
    # handler uses.
    context 'when the tax engine fails at completion' do
      let(:cart) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: user) } }

      def complete_fails_with(code, message)
        error = Spree::ServiceModule::ResultError.new({ code: code, message: message })
        allow(Spree::Carts::Complete).to receive(:call).and_return(Spree::ServiceModule::Result.new(false, cart, error))
      end

      it 'answers an outage with 503 so the client retries' do
        complete_fails_with('tax_provider_unavailable', 'Tax could not be calculated right now.')

        post :complete, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:service_unavailable)
        expect(json_response['error']['code']).to eq('tax_provider_unavailable')
        expect(json_response['error']['message']).to eq('Tax could not be calculated right now.')
      end

      it 'answers a refusal with 422 and what the engine said' do
        complete_fails_with('tax_calculation_refused', 'Zip is not valid for the state.')

        post :complete, params: { id: cart.prefixed_id }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('tax_calculation_refused')
        expect(json_response['error']['message']).to eq('Zip is not valid for the state.')
      end
    end

    # SANDBOX-V2-2Q: the gateway took the money, then the cart could not
    # become an order. The buyer is still on the page, so the money goes
    # back now and they can pay again.
    context 'when a paid cart cannot be completed' do
      let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
      let(:payment_session) do
        Spree::PaymentSessions::Bogus.create!(
          external_id: 'bogus_1',
          external_data: { 'client_secret' => 'bogus_secret_1' },
          status: 'pending',
          currency: 'USD',
          cart: order,
          payment_method: payment_method,
          amount: order.reload.total
        )
      end

      before do
        allow(Rails.error).to receive(:report)
        payment_session.settle_payment!(captured: true)
        payment_session.complete
        order.update_column(:email, nil)
      end

      it 'returns the payment and tells the buyer to pay again' do
        post :complete, params: { id: order.prefixed_id }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('payment_returned')
        expect(json_response['error']['message']).to eq(I18n.t('spree.payment_returned'))

        payment = payment_session.own_payment
        expect(payment.status).to eq('invalid')
        expect(payment.refunds.sole.amount).to eq(payment.amount)
        expect(payment_session.reload.status).to eq('canceled')
        expect(order.reload).not_to be_completion_claimed
      end

      # Stock held by another cart's reservation may come back; the webhook
      # job waits for it before returning the money.
      it 'keeps the payment while the cart is only out of stock' do
        error = Spree::ServiceModule::ResultError.new({ code: 'validation_failed', errors: [{ code: 'out_of_stock', message: 'Sold out' }] })
        allow(Spree::Carts::Complete).to receive(:call).and_return(Spree::ServiceModule::Result.new(false, order, error))

        post :complete, params: { id: order.prefixed_id }

        expect(json_response['error']['code']).to eq('cart_cannot_complete')
        expect(payment_session.own_payment.status).to eq('completed')
      end
    end

    context 'when order cannot be completed' do
      let(:incomplete_order) { spree_carts(:other_filled).tap { |cart| cart.update!(customer: user) } }

      it 'returns unprocessable entity with cart_cannot_complete code' do
        post :complete, params: { id: incomplete_order.prefixed_id }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('cart_cannot_complete')
      end

      # The workflow names what is missing in a hash, which used to reach the
      # client printed whole as Ruby.
      it 'says what is missing in words, with the requirements in the details' do
        incomplete_order.update!(email: user.email, ship_address: spree_addresses(:cabin), bill_address: spree_addresses(:office))
        incomplete_order.rebuild_fulfillments!

        post :complete, params: { id: incomplete_order.prefixed_id }

        error = json_response['error']
        expect(response).to have_http_status(:unprocessable_content)
        expect(error['message']).to include(I18n.t('spree.checkout_requirements.payment_required'))
        expect(error['message']).not_to include('=>')
        expect(error['message']).not_to include('{')
        expect(error['details']['code']).to eq('validation_failed')
        expect(error['details']['errors']).to include(a_hash_including('code' => 'payment_required'))
      end

      it 'carries the reason a hash failure gives beside its message' do
        error = Spree::ServiceModule::ResultError.new({ code: 'cart_changed', current_total: 12.5 })
        allow(Spree::Carts::Complete).to receive(:call).
          and_return(Spree::ServiceModule::Result.new(false, incomplete_order, error))

        post :complete, params: { id: incomplete_order.prefixed_id }

        expect(json_response['error']['code']).to eq('cart_cannot_complete')
        expect(json_response['error']['details']).to include('code' => 'cart_changed', 'current_total' => 12.5)
        # Named only by its reason, so the reason is what it says.
        expect(json_response['error']['message']).to eq(I18n.t('spree.cart_changed', default: 'Cart changed'))
      end

      it 'keeps the message of a hash failure that carries one' do
        error = Spree::ServiceModule::ResultError.new({ code: 'payment_failed', message: 'Card declined.' })
        allow(Spree::Carts::Complete).to receive(:call).
          and_return(Spree::ServiceModule::Result.new(false, incomplete_order, error))

        post :complete, params: { id: incomplete_order.prefixed_id }

        expect(json_response['error']['message']).to eq('Card declined.')
        expect(json_response['error']['details']).to eq('code' => 'payment_failed')
      end
    end

    context 'when order was already completed by the gateway' do
      let(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }

      it 'returns the completed order via JWT' do
        post :complete, params: { id: completed_order.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['number']).to eq(completed_order.number)
      end

      it "returns a guest's completed order via spree token" do
        completed_order.update_columns(customer_id: nil)
        request.headers['Authorization'] = nil
        request.headers['x-spree-token'] = completed_order.token

        post :complete, params: { id: completed_order.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['number']).to eq(completed_order.number)
      end

      it "asks for a sign-in before returning a customer's order to its spree token" do
        request.headers['Authorization'] = nil
        request.headers['x-spree-token'] = completed_order.token

        post :complete, params: { id: completed_order.prefixed_id }

        expect(response).to have_http_status(:unauthorized)
      end

      it 'returns forbidden without valid authentication' do
        request.headers['Authorization'] = nil

        post :complete, params: { id: completed_order.prefixed_id }

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with guest cart token' do
      let(:guest_order) do
        cart = spree_carts(:other_filled).tap { |cart| cart.update!(customer: nil, email: 'guest@example.com') }
        cart.update!(ship_address: spree_addresses(:cabin), bill_address: spree_addresses(:office))
        cart.rebuild_fulfillments!
        cart.set_fulfillments_cost
        cart
      end

      it 'completes via spree token' do
        if Spree::DeliveryMethod.none?
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 4',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
          )
        end
        request.headers['Authorization'] = nil
        request.headers['x-spree-token'] = guest_order.token

        create_payment(
          source: spree_credit_cards(:ready_to_ship).tap { |card| card.number = '4111111111111111' },
          response_code: 'BGS-3',
          cart: guest_order,
          order: nil,
          amount: guest_order.reload.total
        ).tap(&:create_payment_profile)

        post :complete, params: { id: guest_order.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(guest_order.reload.completed_at).to be_present
      end
    end
  end
end
