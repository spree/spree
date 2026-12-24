require 'spec_helper'

# The external-reference behaviour is one concern shared by every connector-facing
# admin controller, so it is proved once here against two controllers that reach
# persistence very differently: products write through a workflow, stock locations
# through the plain resource controller. A regression in either shape shows up here.
RSpec.describe 'Admin API external references', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  describe Spree::Api::V3::Admin::ProductsController do
    let!(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'Widget') } }

    it 'records the identity a connector sends when creating' do
      post :create, params: { name: 'Synced Widget',
                              external_references: [{ system: 'pim', external_id: 'SKU-1' }] }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['external_references']).to eq('pim' => 'SKU-1')
    end

    # Products create through a workflow, not build_resource — the path where
    # a re-sent feed row used to persist a duplicate and then 422 writing the
    # reference.
    it 'updates the existing product when the feed re-sends a known key' do
      product.set_external_id('pim', 'SKU-1')

      expect do
        post :create, params: { name: 'Widget Renamed',
                                external_references: [{ system: 'pim', external_id: 'SKU-1' }] }, as: :json
      end.not_to change(Spree::Product, :count)

      expect(response).to have_http_status(:ok)
      expect(product.reload.name).to eq('Widget Renamed')
    end

    it 'keeps one product identifiable in two systems at once' do
      product.set_external_id('pim', 'SKU-1')

      patch :update, params: { id: product.prefixed_id,
                               external_references: [{ system: 'erp', external_id: 'MAT-100' }] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['external_references']).to eq('pim' => 'SKU-1', 'erp' => 'MAT-100')
    end

    # Read and write shapes match: a client can PATCH back exactly what it read.
    it 'accepts the same map shape it renders' do
      patch :update, params: { id: product.prefixed_id,
                               external_references: { erp: 'MAT-100', pim: 'SKU-1' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['external_references']).to eq('erp' => 'MAT-100', 'pim' => 'SKU-1')
    end

    it 'addresses a product by its external identity' do
      product.set_external_id('erp', 'MAT-100')

      patch :update, params: { id: 'external:erp:MAT-100', name: 'Renamed By ERP' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.name).to eq('Renamed By ERP')
    end

    it 'does not reach a product in another store through its external id' do
      elsewhere = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      )
      elsewhere.set_external_id('erp', 'MAT-999')

      patch :update, params: { id: 'external:erp:MAT-999', name: 'Hijacked' }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(elsewhere.reload.name).not_to eq('Hijacked')
    end

    it 'still resolves a prefixed id when no external identity is used' do
      patch :update, params: { id: product.prefixed_id, name: 'Renamed Normally' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(product.reload.name).to eq('Renamed Normally')
    end
  end

  describe Spree::Api::V3::Admin::StockLocationsController do
    let!(:stock_location) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store,
        name: 'Main'
      )
    end

    it 'upserts rather than duplicating when the feed re-sends a known id' do
      stock_location.set_external_id('erp', 'WH-1')

      expect do
        post :create, params: { name: 'Main Renamed',
                                external_references: [{ system: 'erp', external_id: 'WH-1' }] }, as: :json
      end.not_to change(Spree::StockLocation, :count)

      expect(stock_location.reload.name).to eq('Main Renamed')
    end

    it 'creates a new record when the external id is unknown' do
      expect do
        post :create, params: { name: 'Second Warehouse',
                                external_references: [{ system: 'erp', external_id: 'WH-2' }] }, as: :json
      end.to change(Spree::StockLocation, :count).by(1)

      expect(Spree::StockLocation.with_external_id('erp', 'WH-2')).to exist
    end

    it 'does not treat another store external id as a match, so the feed creates its own row' do
      other_store = spree_stores(:other)
      Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: other_store
      ).set_external_id('erp', 'WH-9')

      expect do
        post :create, params: { name: 'Ours', external_references: [{ system: 'erp', external_id: 'WH-9' }] }, as: :json
      end.to change { store.stock_locations.count }.by(1)

      expect(store.stock_locations.with_external_id('erp', 'WH-9').take.name).to eq('Ours')
    end
  end
end

RSpec.describe Spree::Api::V3::Admin::OrdersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  # An ERP that pushed its own order number wants to read the order back by
  # it; OrdersController resolves its resource itself, so this proves the
  # external addressing survives that override.
  it 'reaches an order by the number an external system pushed onto it' do
    order = spree_orders(:placed)
    order.set_external_id('erp', 'SO-8812')

    get :show, params: { id: 'external:erp:SO-8812' }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['id']).to eq(order.prefixed_id)
  end
end

RSpec.describe Spree::Api::V3::Admin::OrdersController, 'upsert by external id', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  # A replayed feed row must keep the address it sent rather than having it
  # dropped on the way through the update action. Create and update now name
  # addresses identically, so this guards against them diverging again.
  it 'keeps an address the create payload names when the feed replays a known key' do
    order = spree_orders(:empty)
    order.set_external_id('erp', 'SO-1')

    expect do
      post :create, params: {
        email: 'buyer@example.com',
        shipping_address: { first_name: 'Ada', last_name: 'Lovelace', address1: '1 Main St',
                            city: 'New York', postal_code: '10001', phone: '555-0100',
                            country_code: 'US', state_code: 'NY' },
        external_references: [{ system: 'erp', external_id: 'SO-1' }]
      }, as: :json
    end.not_to change(Spree::Order, :count)

    expect(response).to have_http_status(:ok)
    expect(order.reload.email).to eq('buyer@example.com')
    expect(order.ship_address&.address1).to eq('1 Main St')
  end

  context 'with a key that writes orders but cannot read customers' do
    let(:orders_key) do
      Spree::ApiKey.create!(
        name: 'API key 1',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['write_orders']
      )
    end
    let(:headers) { { 'x-spree-api-key' => orders_key.plaintext_token } }

    it 'refuses to reassign the matched order to another customer' do
      original_customer = spree_customers(:jane)
      order = spree_orders(:empty).tap { |order| order.update!(customer: original_customer) }
      order.set_external_id('erp', 'SO-2')

      post :create, params: {
        customer_id: spree_customers(:sam).prefixed_id,
        external_references: [{ system: 'erp', external_id: 'SO-2' }]
      }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(order.reload.customer).to eq(original_customer)
    end
  end
end

RSpec.describe Spree::Api::V3::Admin::MediaController, 'upsert by external id', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:product) { spree_products(:shirt) }

  before { request.headers.merge!(headers) }

  # `url` and `signed_id` say how to fetch the bytes; neither is an attribute
  # on the row. A DAM re-posting an asset it already synced must not have them
  # reinterpreted as attributes by the update action.
  it 'accepts a replay carrying the create payload\'s fetch keys' do
    media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
    media.set_external_id('dam', 'ASSET-1')

    expect do
      post :create, params: {
        product_id: product.prefixed_id,
        url: 'https://dam.example.com/asset-1.jpg',
        alt: 'A widget',
        external_references: { dam: 'ASSET-1' }
      }, as: :json
    end.not_to change(Spree::Media, :count)

    expect(response).to have_http_status(:ok)
    expect(media.reload.alt).to eq('A widget')
  end
end

RSpec.describe Spree::Api::V3::Admin::CategoriesController, 'conflicting external id', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  it 'reports a key that already names another record rather than raising' do
    taken = Spree::Category.create!(name: 'Category 1')
    taken.set_external_id('pim', 'CAT-1')

    patch :update, params: {
      id: Spree::Category.create!(name: 'Category 2').prefixed_id,
      external_references: { pim: 'CAT-1' }
    }, as: :json

    expect(response).to have_http_status(:unprocessable_content)
    expect(json_response['error']['code']).to eq('conflicting_external_reference')
  end
end

RSpec.describe Spree::Api::V3::Admin::CompaniesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  # A division is a tree node like any other, so a connector can key it the
  # same way it keys the legal entity.
  it 'records the identity a connector sends for a division' do
    company = Spree::Company.create!(name: 'Acme Corp 1', store: store)
    division = Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company)

    patch :update, params: { id: division.prefixed_id,
                             external_references: { crm: 'DIV-1' } }, as: :json

    expect(response).to have_http_status(:ok)
    expect(division.reload.external_id_for('crm')).to eq('DIV-1')
  end
end

RSpec.describe Spree::Api::V3::Admin::Orders::InvoicesController, 'external id already recorded', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  let!(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end
  let(:order) { spree_orders(:placed) }
  let(:pdf) do
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'FV-2.pdf', content_type: 'application/pdf',
      service_name: Spree.private_storage_service_name
    )
  end

  def upload(external_references)
    post :create, params: { order_id: order.prefixed_id, kind: 'invoice', number: 'FV/2', file_signed_id: pdf.signed_id,
                            external_references: external_references }, as: :json
  end

  def invoice_for(order, number:)
    Spree::Invoice.create!(
      order: order, store: store, issuer: Spree::Invoice.issuer_for(order), kind: 'invoice', source: 'uploaded',
      number: number, issued_on: Date.current, currency: 'USD', total: 100, net_total: 81.30, tax_total: 18.70, file: pdf
    )
  end

  # An invoice never changes, so the upsert other resources get would only
  # fail; and a key refused after saving would leave the invoice behind.
  it 'refuses the upload before writing anything, wherever the key is recorded' do
    invoice_for(order, number: 'FV/1').set_external_id('ksef', 'KSEF-1')
    invoice_for(spree_orders(:other_placed), number: 'FV/3').set_external_id('sdi', 'SDI-1')

    [{ ksef: 'KSEF-1' }, { sdi: 'SDI-1' }, { 'not a key' => 'X-1' }].each do |references|
      expect { upload(references) }.not_to change(Spree::Invoice, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('conflicting_external_reference')
    end
  end

  it 'records a new key on the uploaded invoice' do
    upload(ksef: 'KSEF-2')

    expect(response).to have_http_status(:created)
    expect(json_response['external_references']).to eq('ksef' => 'KSEF-2')
  end
end
