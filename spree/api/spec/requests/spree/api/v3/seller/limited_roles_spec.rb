require 'spec_helper'

# Staff can give a seller's member any subset of the seller permissions, so
# each one is tested on its own here, not only in the starter roles
# (docs/plans/6.2-seller-permissions.md).
RSpec.describe 'Seller API with limited roles', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let!(:owner) do
    Spree.admin_user_class.create!(email: 'owner@example.com', password: 'secret123').tap { |user| seller.add_user(user) }
  end

  let!(:order) { spree_orders(:ready_to_ship).tap { |order| order.update!(seller: seller) } }
  let(:fulfillment) { order.fulfillments.first }

  def member_with(*permissions)
    role = Spree::Role.create!(name: "Role #{SecureRandom.hex(4)}", resource: seller, permissions: permissions)
    Spree.admin_user_class.create!(email: "member-#{SecureRandom.hex(4)}@example.com", password: 'secret123').tap do |user|
      seller.add_user(user, role)
    end
  end

  def headers_for(user)
    {
      'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(
        user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
      )}",
      'X-Spree-Seller-Id' => seller.prefixed_id
    }
  end

  def json = response.parsed_body

  describe 'each read permission on its own' do
    let(:endpoints) do
      {
        'read_orders' => '/api/v3/seller/orders',
        'read_fulfillments' => "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments",
        'read_products' => '/api/v3/seller/products',
        'read_product_types' => '/api/v3/seller/product_types',
        'read_stock' => '/api/v3/seller/stock_locations',
        'read_delivery_methods' => '/api/v3/seller/delivery_methods',
        'read_package_types' => '/api/v3/seller/package_types',
        'read_seller_profile' => '/api/v3/seller/profile',
        'read_seller_team' => '/api/v3/seller/team',
        'read_seller_earnings' => '/api/v3/seller/payouts'
      }
    end

    # Until 6.5, a role not linked to a definition reaches the team through
    # `seller_profile`.
    let(:implied) { { 'read_seller_profile' => %w[read_seller_team] } }

    Spree.permissions.grantable_keys(:seller).grep(/\Aread_/).each do |key|
      it "#{key} opens its own endpoints and no others" do
        headers = headers_for(member_with(key))
        allowed = [key, *implied[key]]

        endpoints.each do |endpoint_key, path|
          get path, headers: headers

          expected = allowed.include?(endpoint_key) ? :ok : :forbidden
          expect(response).to have_http_status(expected), "#{key} → #{path}: #{response.status}"
        end
      end
    end
  end

  describe 'what every member may do' do
    let(:headers) { headers_for(member_with('read_seller_earnings')) }

    it 'reads /me with the seller details the panel needs' do
      get '/api/v3/seller/me', headers: headers

      expect(response).to have_http_status(:ok)
      expect(json['sellers'].first).to include(
        'id' => seller.prefixed_id, 'name' => seller.name, 'status' => 'approved', 'sellable' => seller.sellable?,
        'timezone' => store.preferred_timezone, 'default_currency' => store.default_currency,
        'supported_currencies' => store.supported_currencies_list.map(&:iso_code), 'logo_url' => nil,
        'owner' => false
      )
    end

    it 'lists a seller once, and says whether they own it' do
      seller.add_user(owner, Spree::Role.create!(name: 'Second', resource: seller, permissions: %w[read_orders]))

      get '/api/v3/seller/me', headers: headers_for(owner)

      expect(json['sellers'].map { |row| [row['id'], row['owner']] }).to eq([[seller.prefixed_id, true]])
    end

    it 'uploads a file' do
      post '/api/v3/seller/files',
           params: { file: Rack::Test::UploadedFile.new(StringIO.new('photo'), 'image/png', original_filename: 'me.png') },
           headers: headers

      expect(response).to have_http_status(:created)
    end
  end

  describe 'fulfillments without orders' do
    let(:headers) { headers_for(member_with('write_fulfillments')) }

    it 'lists, reads and updates a parcel' do
      get "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}", headers: headers
      expect(response).to have_http_status(:ok)

      patch "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}",
            params: { tracking: '1Z999' }, headers: headers, as: :json
      expect(response).to have_http_status(:ok)
      expect(fulfillment.reload.tracking).to eq('1Z999')
    end

    it 'reaches deliveries and labels' do
      get "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}/deliveries", headers: headers
      expect(response).to have_http_status(:ok)

      get "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}/labels", headers: headers
      expect(response).to have_http_status(:ok)
    end

    it "still cannot reach another seller's order" do
      other_order = spree_orders(:other_ready_to_ship).tap { |record| record.update!(seller: spree_sellers(:lakeside)) }

      get "/api/v3/seller/orders/#{other_order.prefixed_id}/fulfillments", headers: headers

      expect(response).to have_http_status(:not_found)
    end

    it "cannot reprice the order through a parcel's rate, origin or a split" do
      base = "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}"
      rate = fulfillment.delivery_rates.first

      patch base, params: { selected_delivery_rate_id: rate.prefixed_id }, headers: headers, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(json.dig('error', 'details', 'required_permission')).to eq('write_orders')

      patch base, params: { stock_location_id: fulfillment.stock_location.prefixed_id }, headers: headers, as: :json
      expect(response).to have_http_status(:forbidden)

      patch "#{base}/split", params: { variant_id: order.line_items.first.variant.prefixed_id, quantity: 1 },
                             headers: headers, as: :json
      expect(response).to have_http_status(:forbidden)

      patch "#{base}/fulfill", params: { items: [{ item_id: order.line_items.first.prefixed_id, quantity: 1 }] },
                               headers: headers, as: :json
      expect(response).to have_http_status(:forbidden)
    end

    it 'cannot change a parcel with orders alone' do
      patch "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}",
            params: { tracking: '1Z999' }, headers: headers_for(member_with('write_orders')), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(json.dig('error', 'details', 'required_permission')).to eq('write_fulfillments')
    end

    it 'cannot change a parcel with read_fulfillments' do
      patch "/api/v3/seller/orders/#{order.prefixed_id}/fulfillments/#{fulfillment.prefixed_id}",
            params: { tracking: '1Z999' }, headers: headers_for(member_with('read_fulfillments')), as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'tax identifiers' do
    let!(:tax_identifier) { seller.tax_identifiers.create!(kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0)) }

    it 'are read with read_seller_profile' do
      get '/api/v3/seller/tax_identifiers', headers: headers_for(member_with('read_seller_profile'))

      expect(response).to have_http_status(:ok)
      expect(json['data'].map { |row| row['id'] }).to eq([tax_identifier.prefixed_id])
    end

    it 'are changed only with write_seller_profile' do
      patch "/api/v3/seller/tax_identifiers/#{tax_identifier.prefixed_id}",
            params: { value: tax_identifier.value }, headers: headers_for(member_with('read_seller_profile')), as: :json
      expect(response).to have_http_status(:forbidden)

      delete "/api/v3/seller/tax_identifiers/#{tax_identifier.prefixed_id}", headers: headers_for(member_with('write_seller_profile'))
      expect(response).to have_http_status(:no_content)
    end

    it 'are refused with orders' do
      get '/api/v3/seller/tax_identifiers', headers: headers_for(member_with('write_orders'))

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'stock on a product save' do
    let(:product) { spree_products(:shirt).tap { |record| record.update!(seller: seller) } }
    let(:stock_location) { create_stock_location(name: 'Seller shelf', store: store, seller: seller) }
    let(:payload) do
      {
        variants: [{
          id: product.default_variant.prefixed_id,
          stock_levels: [{ stock_location_id: stock_location.prefixed_id, count_on_hand: 7 }]
        }]
      }
    end

    it 'is refused without write_stock, naming the permission' do
      patch "/api/v3/seller/products/#{product.prefixed_id}",
            params: payload, headers: headers_for(member_with('write_products')), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(json.dig('error', 'details', 'required_permission')).to eq('write_stock')
      expect(product.default_variant.stock_items.find_by(stock_location: stock_location)&.count_on_hand.to_i).to eq(0)
    end

    it 'is saved with write_stock' do
      patch "/api/v3/seller/products/#{product.prefixed_id}",
            params: payload, headers: headers_for(member_with('write_products', 'write_stock')), as: :json

      expect(response).to have_http_status(:ok)
      expect(product.default_variant.stock_items.find_by(stock_location: stock_location).count_on_hand).to eq(7)
    end

    it 'refuses switching inventory tracking off without write_stock' do
      patch "/api/v3/seller/products/#{product.prefixed_id}",
            params: { variants: [{ id: product.default_variant.prefixed_id, track_inventory: false }] },
            headers: headers_for(member_with('write_products')), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(product.default_variant.reload.track_inventory).to be(true)
    end

    it 'leaves a save without stock alone' do
      patch "/api/v3/seller/products/#{product.prefixed_id}",
            params: { name: 'Renamed' }, headers: headers_for(member_with('write_products')), as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.name).to eq('Renamed')
    end
  end

  describe 'a product import with a stock column' do
    let(:creator) { member_with('write_products', 'write_stock') }
    let!(:stock_location) { create_stock_location(name: 'Seller shelf', store: store, seller: seller) }
    let(:import) do
      csv = "slug,sku,name,price,inventory_count\nseller-lamp,LAMP-1,Seller Lamp,42.00,5\n"
      signed_id = ActiveStorage::Blob.create_and_upload!(
        io: StringIO.new(csv), filename: 'products.csv', content_type: 'text/csv'
      ).signed_id

      post '/api/v3/seller/imports',
           params: { type: 'products', attachment_signed_id: signed_id }, headers: headers_for(creator)
      Spree::Import.find_by_prefix_id(json['id']).tap { |record| record.update!(preferred_inline: true) }
    end

    it 'cannot be confirmed by a member without write_stock' do
      patch "/api/v3/seller/imports/#{import.prefixed_id}/complete_mapping", headers: headers_for(member_with('write_products'))

      expect(response).to have_http_status(:forbidden)
      expect(json.dig('error', 'details', 'required_permission')).to eq('write_stock')
      expect(seller.products.find_by(slug: 'seller-lamp')).to be_nil
    end

    it 'keeps none of the mappings a refused confirmation sent' do
      patch "/api/v3/seller/imports/#{import.prefixed_id}/complete_mapping",
            params: { mappings: [{ schema_field: 'price', file_column: '' }] },
            headers: headers_for(member_with('write_products')), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(import.mappings.find_by(schema_field: 'price').file_column).to eq('price')
    end

    it 'is confirmed by a member with write_stock' do
      patch "/api/v3/seller/imports/#{import.prefixed_id}/complete_mapping", headers: headers_for(creator)

      expect(response).to have_http_status(:ok)
      expect(seller.products.find_by(slug: 'seller-lamp').default_variant.total_on_hand).to eq(5)
    end

    it 'cannot have its rows retried by a member without write_stock' do
      patch "/api/v3/seller/imports/#{import.prefixed_id}/retry_failed_rows", headers: headers_for(member_with('write_products'))

      expect(response).to have_http_status(:forbidden)
    end

    it 'needs only write_products without a stock column' do
      csv = "slug,sku,name,price\nseller-desk,DESK-1,Seller Desk,99.00\n"
      signed_id = ActiveStorage::Blob.create_and_upload!(
        io: StringIO.new(csv), filename: 'products.csv', content_type: 'text/csv'
      ).signed_id
      headers = headers_for(member_with('write_products'))

      post '/api/v3/seller/imports', params: { type: 'products', attachment_signed_id: signed_id }, headers: headers
      Spree::Import.find_by_prefix_id(json['id']).update!(preferred_inline: true)
      patch "/api/v3/seller/imports/#{json['id']}/complete_mapping", headers: headers

      expect(response).to have_http_status(:ok)
      expect(seller.products.find_by(slug: 'seller-desk')).to be_present
    end
  end

  describe 'the team list' do
    it 'shows a member holding two roles once' do
      member = member_with('read_seller_team')
      seller.add_user(member, Spree::Role.create!(name: 'Second', resource: seller, permissions: %w[read_orders]))

      get '/api/v3/seller/team', headers: headers_for(member)

      expect(response).to have_http_status(:ok)
      expect(json['data'].count { |row| row['id'] == member.prefixed_id }).to eq(1)
    end

    it 'says which members are owners' do
      member = member_with('read_seller_team')

      get '/api/v3/seller/team', headers: headers_for(member)

      expect(json['data'].to_h { |row| [row['id'], row['owner']] }).to eq(
        owner.prefixed_id => true, member.prefixed_id => false
      )
    end

    it 'says which pending invitations would make an owner' do
      member = member_with('read_seller_team')
      catalog = Spree::Role.create!(name: 'Catalog', resource: seller, permissions: %w[read_products])
      seller.invitations.create!(email: 'owner-invite@example.com', role: seller.default_user_role, inviter: owner, skip_email: true)
      seller.invitations.create!(email: 'catalog-invite@example.com', role: catalog, inviter: owner, skip_email: true)

      get '/api/v3/seller/invitations', headers: headers_for(member)

      expect(json['data'].to_h { |row| [row['email'], row['owner']] }).to eq(
        'owner-invite@example.com' => true, 'catalog-invite@example.com' => false
      )
    end
  end
end
