require 'spec_helper'

# What an application a customer connected may do in the Store API with its
# token. docs/plans/6.2-store-mcp-and-ucp.md, "Who checks the scopes".
RSpec.describe 'Customer grants in the Store API', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:other_customer) { spree_customers(:draft_buyer) }
  let(:api_key) { create_api_key(store: store, name: 'Storefront', key_type: 'publishable') }
  let(:application) do
    store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://agent.example/cb', confidential: false)
  end
  let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: customer) } }
  let(:order) { spree_orders(:shipped).tap { |order| order.update!(customer: customer) } }

  before { stub_store_preferences(storefront_url: 'https://shop.example') }

  # Stored answers need a real cache. The controller is loaded first, because
  # its rate limits keep the cache they find then, for every later spec.
  def use_real_cache
    'Spree::Api::V3::Store::CartsController'.constantize
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
  end

  def grant(*scopes, owner: customer, **attributes)
    application.access_tokens.create!(
      { resource_owner: owner, scopes: scopes.map { |scope| "dev.ucp.shopping.#{scope}" }.join(' '), expires_in: 3600,
        resource: 'https://shop.example/mcp', store_id: store.id, use_refresh_token: true }.merge(attributes)
    )
  end

  def call(method, path, token, params: nil, headers: {}, key: api_key.token)
    bearer = token.respond_to?(:plaintext_token) ? token.plaintext_token : token
    process(method, "/api/v3/store/#{path}",
            params: params&.to_json,
            headers: { 'X-Spree-Api-Key' => key, 'Authorization' => ("Bearer #{bearer}" if bearer),
                       'Content-Type' => 'application/json' }.compact.merge(headers))
    response
  end

  def error
    response.parsed_body['error']
  end

  def lacks_scope(scope)
    include('code' => 'access_denied', 'details' => { 'required_scope' => "dev.ucp.shopping.#{scope}" })
  end

  describe 'the endpoints a grant reaches' do
    cart = 'cart:manage'
    checkout = 'checkout:manage'
    read = 'order:read'
    manage = 'order:manage'
    opened = {
      'carts' => { index: cart, show: cart, create: cart, update: cart, destroy: cart, associate: cart, complete: checkout },
      'carts/items' => { create: cart, update: cart, destroy: cart },
      'carts/discount_codes' => { create: cart, destroy: cart },
      'carts/gift_cards' => { create: cart, destroy: cart },
      'carts/addresses' => { index: checkout },
      'carts/fulfillments' => { update: checkout },
      'carts/payments' => { create: checkout },
      'carts/payment_sessions' => { create: checkout, show: checkout, update: checkout, complete: checkout },
      'carts/store_credits' => { create: checkout, destroy: checkout },
      'customer/addresses' => { index: checkout, show: checkout },
      'customer/orders' => { index: read, show: read },
      'orders' => { show: read },
      'orders/returns' => { index: read, show: read, label: read, create: manage },
      'orders/claims' => { index: read, show: read, create: manage },
      'orders/invoices' => { index: read, download: read },
      'orders/documents' => { index: read, download: read },
      'orders/invoice_requests' => { create: manage }
    }.flat_map { |controller, actions| actions.map { |action, scope| [[controller, action.to_s], scope] } }.to_h

    # They read no bearer token, so a grant is worth nothing there.
    without_bearer = [
      %w[auth create], %w[auth refresh], %w[auth logout], %w[oauth/tokens create], %w[oauth/tokens revoke],
      %w[customers create], %w[customer/password_resets create], %w[customer/password_resets update], %w[feeds show]
    ]

    let(:routes) do
      Spree::Core::Engine.routes.routes.filter_map do |route|
        controller = route.defaults[:controller].to_s[%r{\Aspree/api/v3/store/(.+)\z}, 1]
        next if controller.nil? || route.verb.blank? || route.verb == 'PUT'

        path = route.path.spec.to_s.delete_suffix('(.:format)').gsub(/:\w+/, 'x_1').delete_prefix('/api/v3/store/')
        { target: [controller, route.defaults[:action]], verb: route.verb.downcase.to_sym, path: path }
      end
    end

    it 'are the ones named here, each refusing a grant without its scope' do
      expect(routes.pluck(:target)).to include(*opened.keys)

      aggregate_failures do
        routes.each do |route|
          scope = opened[route[:target]]
          next if scope.nil?

          others = %w[cart:manage checkout:manage order:read order:manage] - [scope]
          call(route[:verb], route[:path], grant(*others))
          expect(error).to lacks_scope(scope), "#{route} answered #{response.status}"
        end
      end
    end

    it 'leave every other endpoint closed, whatever the scopes' do
      token = grant('cart:manage', 'checkout:manage', 'order:read', 'order:manage')

      aggregate_failures do
        routes.each do |route|
          next if opened.key?(route[:target]) || without_bearer.include?(route[:target])

          call(route[:verb], route[:path], token)
          expect([response.status, response.parsed_body.dig('error', 'code')]).to eq([403, 'access_denied']), "#{route} answered #{response.status}"
        end
      end
    end

    it 'are named with a scope the server offers' do
      expect { Class.new(Spree::Api::V3::Store::BaseController) { accepts_customer_grant 'read_orders', only: :show } }.
        to raise_error(ArgumentError, /read_orders/)
    end
  end

  describe 'cart:manage' do
    let(:token) { grant('cart:manage') }

    it "opens the customer's carts and no one else's" do
      call(:post, 'carts', token)
      expect(response).to have_http_status(:created)
      expect(Spree::Cart.find_by_prefix_id!(response.parsed_body['id']).customer).to eq(customer)

      cart
      call(:get, 'carts', token)
      expect(response.parsed_body['data'].pluck('id')).to include(cart.prefixed_id)

      variant = spree_products(:lamp).default_variant
      call(:post, "carts/#{cart.prefixed_id}/items", token, params: { variant_id: variant.prefixed_id })
      expect(response).to have_http_status(:created)

      spree_carts(:other_filled).update!(customer: other_customer)
      call(:get, "carts/#{spree_carts(:other_filled).prefixed_id}", token)
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'delivery choices and saved addresses sent with a cart' do
    let(:address) { spree_addresses(:shipped_shipping).tap { |address| address.update!(owner: customer) } }

    it 'need checkout:manage too' do
      id = address.prefixed_id
      aggregate_failures do
        [{ fulfillments: [] }, { preferred_stock_location_id: nil }, { shipping_address_id: id }, { billing_address_id: id },
         { shipping_address: { id: id } }, { billing_address: { id: id } }].each do |params|
          call(:patch, "carts/#{cart.prefixed_id}", grant('cart:manage'), params: params)
          expect(error).to lacks_scope('checkout:manage'), params.to_s
          call(:post, 'carts', grant('cart:manage'), params: params)
          expect(error).to lacks_scope('checkout:manage'), params.to_s
        end
      end

      call(:patch, "carts/#{cart.prefixed_id}", grant('cart:manage', 'checkout:manage'), params: { shipping_address_id: id })
      expect(response).to have_http_status(:ok)
      expect(cart.reload.ship_address).to eq(address)
    end

    it "do not put the customer's default addresses on a cart unless it is there" do
      customer.update!(ship_address: address, bill_address: address)
      shown = -> { response.parsed_body.values_at('shipping_address', 'billing_address').compact.pluck('id').uniq }
      email = { email: 'jane@example.com' }
      guest = spree_carts(:other_filled)
      associate = lambda do |token|
        guest.update!(customer: nil, ship_address: nil, bill_address: nil)
        call(:patch, "carts/#{guest.prefixed_id}/associate", token, headers: { 'X-Spree-Token' => guest.token })
      end

      [[grant('cart:manage'), []], [grant('cart:manage', 'checkout:manage'), [address.prefixed_id]]].each do |token, expected|
        expect(call(:patch, "carts/#{cart.prefixed_id}", token, params: email)).to have_http_status(:ok)
        expect(shown.call).to eq(expected)
        expect(associate.call(token)).to have_http_status(:ok)
        expect(shown.call).to eq(expected)
      end
      expect(call(:post, 'carts', grant('cart:manage'), params: email)).to have_http_status(:created)
      expect(shown.call).to be_empty
    end

    it 'leave a new address to cart:manage' do
      typed = { address1: '1 New Street', first_name: 'Jane', last_name: 'Doe', phone: '555-555-0199',
                city: 'New York', postal_code: '10118', country_code: 'US', state_code: 'NY' }
      call(:patch, "carts/#{cart.prefixed_id}", grant('cart:manage'), params: { shipping_address: typed })

      expect(response).to have_http_status(:ok)
      expect(customer.addresses.pluck(:address1)).to include('1 New Street')
    end
  end

  describe 'checkout:manage' do
    let(:token) { grant('checkout:manage') }
    let(:payment_method) { spree_payment_methods(:credit_card) }

    def open_session(bearer)
      call(:post, "carts/#{cart.prefixed_id}/payment_sessions", bearer, params: { payment_method_id: payment_method.prefixed_id })
      response.parsed_body['id']
    end

    it "opens a payment session apart from the customer's profile, and pays with it" do
      id = open_session(token)
      expect(response).to have_http_status(:created)
      session = Spree::PaymentSession.find_by_prefix_id!(id)
      expect([session.cart_id, session.customer_profile_attached?]).to eq([cart.id, false])

      call(:patch, "carts/#{cart.prefixed_id}/payment_sessions/#{id}", token, params: { amount: '1.00' })
      expect(response).to have_http_status(:ok)
      call(:patch, "carts/#{cart.prefixed_id}/payment_sessions/#{id}/complete", token)
      expect(response).to have_http_status(:ok)
    end

    it 'does not reach a session the customer opened' do
      jwt = Spree::Api::V3::TestingSupport.generate_jwt(customer)
      id = open_session(jwt)
      path = "carts/#{cart.prefixed_id}/payment_sessions/#{id}"

      [[:get, path], [:patch, path], [:patch, "#{path}/complete"]].each do |method, session_path|
        expect(call(method, session_path, token)).to have_http_status(:not_found)
      end
      expect(call(:get, path, jwt)).to have_http_status(:ok)
    end

    it "reaches the session it opened on a guest's cart once the customer adopts the cart" do
      cart.update!(customer: nil)
      call(:post, "carts/#{cart.prefixed_id}/payment_sessions", token,
           params: { payment_method_id: payment_method.prefixed_id }, headers: { 'X-Spree-Token' => cart.token })
      expect(response).to have_http_status(:created)
      id = response.parsed_body['id']
      cart.update!(customer: customer)

      expect(call(:get, "carts/#{cart.prefixed_id}/payment_sessions/#{id}", token)).to have_http_status(:ok)
    end

    it 'is not offered a method that cannot leave the profile out' do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:payment_sessions_without_customer_profile_supported?).and_return(false)

      open_session(token)

      expect(response).to have_http_status(:unprocessable_content)
      expect(error['code']).to eq('payment_method_unavailable')
    end

    it "reads the customer's addresses" do
      address = spree_addresses(:shipped_shipping)
      address.update!(owner: customer)

      call(:get, 'customers/me/addresses', token)

      expect(response.parsed_body['data'].pluck('id')).to include(address.prefixed_id)
    end

    describe 'completing' do
      let(:cart) { spree_carts(:ready_to_complete).tap { |cart| cart.update!(customer: customer) } }

      it 'places one order when it is retried after the token was renewed' do
        use_real_cache
        headers = { 'Idempotency-Key' => 'complete-1' }
        call(:post, "carts/#{cart.prefixed_id}/complete", token, headers: headers)
        expect(response).to have_http_status(:ok)
        placed = response.parsed_body['id']
        payments = Spree::Payment.count

        renewed = grant('checkout:manage', previous_refresh_token: token.refresh_token)
        expect { call(:post, "carts/#{cart.prefixed_id}/complete", renewed, headers: headers) }.not_to change(Spree::Order, :count)

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['id']).to eq(placed)
        expect(Spree::Payment.count).to eq(payments)
      end

      it "reads no order by the order's own id without order:read" do
        expect(call(:post, "carts/#{order.prefixed_id}/complete", token)).to have_http_status(:not_found)
        expect(call(:post, "carts/#{order.prefixed_id}/complete", grant('checkout:manage', 'order:read'))).to have_http_status(:ok)
      end
    end
  end

  describe 'order:read' do
    let(:token) { grant('order:read') }

    it "reads the customer's orders and no one else's" do
      order
      call(:get, 'customers/me/orders', token)
      expect(response.parsed_body['data'].pluck('id')).to include(order.prefixed_id)

      %w[returns claims invoices documents].each do |part|
        expect(call(:get, "orders/#{order.prefixed_id}/#{part}", token)).to have_http_status(:ok)
      end

      expect(call(:get, "orders/#{spree_orders(:other_shipped).prefixed_id}", token)).to have_http_status(:not_found)
    end

    it 'leaves out what only the customer may use' do
      call(:get, "orders/#{order.prefixed_id}", token)
      expect(response.parsed_body['items'].first).not_to have_key('digital_links')

      call(:get, "orders/#{order.prefixed_id}", Spree::Api::V3::TestingSupport.generate_jwt(customer))
      expect(response.parsed_body['items'].first).to have_key('digital_links')
    end
  end

  describe 'order:manage' do
    it "opens a claim on the customer's order" do
      call(:post, "orders/#{order.prefixed_id}/claims", grant('order:manage'),
           params: { items: [{ line_item_id: order.line_items.first.prefixed_id, quantity: 1 }] })

      expect(response).to have_http_status(:created)
      expect(order.claims.count).to eq(1)
    end
  end

  describe 'a grant that opens nothing' do
    def expect_refusal(token, **options)
      call(:get, 'customers/me/orders', token, **options)
      expect([response.status, error['code']]).to eq([401, 'invalid_token'])
    end

    it 'is one that ended' do
      expect_refusal(grant('order:read', created_at: 2.hours.ago))
      expect_refusal(grant('order:read').tap(&:revoke))
    end

    it 'is one for another resource, or for a storefront address the store had before' do
      expect_refusal(grant('order:read', resource: Spree::Api::Oauth.resource_identifier(:admin)))
      expect_refusal(grant('order:read', resource: 'https://old-shop.example/mcp'))
      expect_refusal(grant('order:read', resource: nil))
    end

    it 'is one owned by staff, or by an erased customer' do
      expect_refusal(grant('order:read', owner: spree_admin_users(:admin)))

      token = grant('order:read')
      customer.update_columns(anonymized_at: Time.current)
      expect_refusal(token)
    end

    it 'is never treated as a guest, not even once its application was deleted' do
      token = grant('cart:manage')
      token.revoke
      expect(call(:post, 'carts', token)).to have_http_status(:unauthorized)

      application.destroy!
      expect(call(:post, 'carts', token)).to have_http_status(:unauthorized)
      expect(call(:post, 'carts', 'undefined')).to have_http_status(:created)
    end

    it 'is any without a publishable key' do
      expect(call(:get, 'customers/me/orders', grant('order:read'), key: nil)).to have_http_status(:unauthorized)
    end
  end

  it 'ends the refresh token a grant was renewed with once it is used' do
    replaced = grant('order:read')
    renewed = grant('order:read', previous_refresh_token: replaced.refresh_token)
    api_key

    # A read may be served from a replica.
    ActiveRecord::Base.while_preventing_writes { call(:get, 'customers/me/orders', renewed) }

    expect(response).to have_http_status(:ok)
    expect(replaced.reload).to be_revoked
  end

  it 'checks the scope before it replays an earlier answer' do
    token = grant('cart:manage')
    use_real_cache
    headers = { 'Idempotency-Key' => 'cart-1' }
    call(:post, 'carts', token, headers: headers)
    expect(response).to have_http_status(:created)
    call(:post, 'carts', token, headers: headers)
    expect(response.headers['Idempotent-Replayed']).to eq('true')

    token.update_columns(scopes: 'dev.ucp.shopping.order:read')
    call(:post, 'carts', token, headers: headers)

    expect(error).to lacks_scope('cart:manage')
  end
end
