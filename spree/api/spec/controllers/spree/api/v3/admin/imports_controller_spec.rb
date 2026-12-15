require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ImportsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  def csv_signed_id(content, filename: 'import.csv')
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(content),
      filename: filename,
      content_type: 'text/csv'
    ).signed_id
  end

  let!(:product_import) { create(:product_import, store: store, user: admin_user) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it 'returns imports for the current store' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |i| i['id'] }).to include(product_import.prefixed_id)
    end

    it 'omits imports owned by other stores' do
      other_import = create(:product_import, store: create(:store), user: admin_user)

      subject
      ids = json_response['data'].map { |i| i['id'] }
      expect(ids).to include(product_import.prefixed_id)
      expect(ids).not_to include(other_import.prefixed_id)
    end
  end

  describe 'GET #show' do
    context 'while processing' do
      before do
        product_import.update_columns(status: 'processing')
        create(:import_row, import: product_import, row_number: 1, status: 'completed')
        create(:import_row, import: product_import, row_number: 2, status: 'completed')
        create(:import_row, import: product_import, row_number: 3, status: 'failed', validation_errors: 'boom')
      end

      it 'returns poll counters without the mapping payload' do
        get :show, params: { id: product_import.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('processing')
        expect(json_response['original_filename']).to eq('products_import.csv')
        expect(json_response['original_file_url']).to include("/imports/#{product_import.prefixed_id}/download")
        expect(json_response['rows_count']).to eq(3)
        expect(json_response['completed_rows_count']).to eq(2)
        expect(json_response['failed_rows_count']).to eq(1)
        # Blob-reading attributes are mapping-state only
        expect(json_response['csv_headers']).to eq([])
        expect(json_response['sample_row']).to eq({})
      end
    end

    it 'returns 404 for an unknown id' do
      get :show, params: { id: 'imp_unknown' }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates a Products import from a signed blob id and advances into mapping' do
      expect {
        post :create,
             params: {
               type: 'products',
               attachment_signed_id: csv_signed_id("slug,sku,name,price\nwidget,W-1,Widget,10.00\n")
             },
             as: :json
      }.to change(Spree::Import, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('mapping')
      expect(json_response['type']).to eq('products')
      expect(json_response['csv_headers']).to eq(%w[slug sku name price])
      expect(json_response['sample_row']).to eq(
        'slug' => 'widget', 'sku' => 'W-1', 'name' => 'Widget', 'price' => '10.00'
      )

      slug_field = json_response['schema_fields'].find { |f| f['name'] == 'slug' }
      expect(slug_field['required']).to eq(true)

      slug_mapping = json_response['mappings'].find { |m| m['schema_field'] == 'slug' }
      expect(slug_mapping['file_column']).to eq('slug')

      created = Spree::Import.find_by_prefix_id(json_response['id'])
      expect(created.user).to eq(admin_user)
      expect(created.owner).to eq(store)
    end

    it 'accepts a preferred delimiter' do
      post :create,
           params: {
             type: 'products',
             delimiter: ';',
             attachment_signed_id: csv_signed_id("slug;sku;name;price\nwidget;W-1;Widget;10.00\n")
           },
           as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['delimiter']).to eq(';')
      expect(json_response['csv_headers']).to eq(%w[slug sku name price])
    end

    context 'for a price list' do
      let(:price_list) { create(:price_list, store: store) }
      let(:csv) { csv_signed_id("sku,currency,min_quantity,price,compare_at_price\nW-1,USD,24,16.50,\n") }

      it 'binds the import to the store\'s list and reports it back' do
        post :create, params: { type: 'price_list_prices', price_list_id: price_list.prefixed_id, attachment: csv }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['type']).to eq('price_list_prices')
        expect(json_response['price_list_id']).to eq(price_list.prefixed_id)
        expect(Spree::Import.find_by_prefix_id(json_response['id']).price_list).to eq(price_list)
      end

      it 'is refused without a list' do
        post :create, params: { type: 'price_list_prices', attachment: csv }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'returns 404 for another store\'s list' do
        foreign = create(:price_list, store: create(:store))

        post :create, params: { type: 'price_list_prices', price_list_id: foreign.prefixed_id, attachment: csv }, as: :json

        expect(response).to have_http_status(:not_found)
      end

      it 'ignores the list on a type that has none' do
        post :create,
             params: { type: 'products', price_list_id: price_list.prefixed_id,
                       attachment_signed_id: csv_signed_id("slug,sku,name,price\nwidget,W-1,Widget,10.00\n") },
             as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['price_list_id']).to be_nil
      end
    end

    context 'with a results_url' do
      # Same allowed-origins gate as ExportsController and the password-reset
      # redirect_url — see validated_results_url.
      it 'stores it when it matches an allowed origin' do
        create(:allowed_origin, store: store, origin: 'https://admin.example.com')

        post :create,
             params: {
               type: 'products',
               attachment_signed_id: csv_signed_id("slug,sku,name,price\nwidget,W-1,Widget,10.00\n"),
               results_url: 'https://admin.example.com/store_abc/settings/imports'
             },
             as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Import.find_by_prefix_id(json_response['id']).results_url)
          .to eq('https://admin.example.com/store_abc/settings/imports')
      end

      it 'silently drops it when it does not match an allowed origin' do
        post :create,
             params: {
               type: 'products',
               attachment_signed_id: csv_signed_id("slug,sku,name,price\nwidget,W-1,Widget,10.00\n"),
               results_url: 'https://evil.example.com/phish'
             },
             as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Import.find_by_prefix_id(json_response['id']).results_url).to be_nil
      end
    end

    it 'rejects unregistered import types' do
      post :create, params: { type: 'Spree::User', attachment_signed_id: csv_signed_id("slug\nx\n") }, as: :json

      # Falls back to Spree::Import which fails the `type` presence validation
      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects an invalid attachment signed id' do
      post :create, params: { type: 'products', attachment_signed_id: 'not-a-signed-id' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects a non-CSV attachment' do
      blob = ActiveStorage::Blob.create_and_upload!(
        io: StringIO.new('{}'), filename: 'import.json', content_type: 'application/json'
      )

      post :create, params: { type: 'products', attachment_signed_id: blob.signed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'marks the import failed when the CSV is unparseable' do
      post :create,
           params: {
             type: 'products',
             attachment_signed_id: csv_signed_id("slug,\"sku\nbroken")
           },
           as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::Import.last.status).to eq('failed')
      expect(Spree::Import.last.processing_errors).to be_present
    end
  end

  describe 'PATCH #complete_mapping' do
    let(:import) do
      create(:product_import, store: store, user: admin_user).tap do |imp|
        imp.attachment.attach(
          io: StringIO.new(csv_content), filename: 'import.csv', content_type: 'text/csv'
        )
        Spree.import_start_mapping_workflow.call(import: imp)
      end
    end

    context 'when every required field auto-mapped' do
      let(:csv_content) { "slug,sku,name,price\nwidget,W-1,Widget,10.00\n" }

      it 'transitions into completed_mapping and enqueues row creation' do
        expect {
          patch :complete_mapping, params: { id: import.prefixed_id }, as: :json
        }.to have_enqueued_job(Spree::Imports::ProcessJob)

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('completed_mapping')
      end

      it 'swaps two columns between fields' do
        patch :complete_mapping, params: {
          id: import.prefixed_id,
          mappings: [{ schema_field: 'name', file_column: 'sku' }, { schema_field: 'sku', file_column: 'name' }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(import.mappings.find_by(schema_field: 'name').file_column).to eq('sku')
        expect(import.mappings.find_by(schema_field: 'sku').file_column).to eq('name')
      end
    end

    context 'when a required column needs manual mapping' do
      let(:csv_content) { "Product Handle,sku,name,price\nwidget,W-1,Widget,10.00\n" }

      it 'applies submitted mappings before completing' do
        patch :complete_mapping,
              params: {
                id: import.prefixed_id,
                mappings: [{ schema_field: 'slug', file_column: 'Product Handle' }]
              },
              as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('completed_mapping')
        expect(import.mappings.find_by(schema_field: 'slug').file_column).to eq('Product Handle')
      end

      it 'returns 422 listing missing required fields when left unmapped' do
        patch :complete_mapping, params: { id: import.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details', 'missing_required_fields')).to eq(['slug'])
        expect(import.reload.status).to eq('mapping')
      end
    end

    context 'when a file column is assigned twice' do
      let(:csv_content) { "slug,sku,name,price\nwidget,W-1,Widget,10.00\n" }

      it 'returns 422 with the mapping validation error' do
        patch :complete_mapping,
              params: {
                id: import.prefixed_id,
                mappings: [{ schema_field: 'description', file_column: 'sku' }]
              },
              as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it 'returns 422 when the import is not in the mapping state' do
      product_import.update_columns(status: 'processing')

      patch :complete_mapping, params: { id: product_import.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  # Operators see every import in their marketplace, including the ones their
  # sellers ran — that is what makes a failed seller upload debuggable without
  # impersonating them. Acting on one is a different question.
  describe 'a seller\'s import' do
    let(:seller) { create(:seller, store: store) }
    let!(:seller_import) { create(:product_import, store: store, seller: seller, user: admin_user) }

    it 'appears in the operator\'s list' do
      get :index, as: :json

      expect(json_response['data'].pluck('id')).to include(seller_import.prefixed_id)
    end

    it 'names the seller, so the list can say whose it is' do
      get :show, params: { id: seller_import.prefixed_id }, as: :json

      expect(json_response['seller_id']).to eq(seller.prefixed_id)
      expect(json_response['seller_name']).to eq(seller.name)
    end

    it 'is readable in full' do
      get :show, params: { id: seller_import.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end

    # A retry re-runs writes into the seller's own catalog, and nothing on the
    # import would record that the operator caused them.
    it 'cannot be retried by the operator' do
      patch :retry_failed_rows, params: { id: seller_import.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'cannot be changed by the operator' do
      seller_import.update_columns(status: 'mapping')

      patch :update, params: { id: seller_import.prefixed_id, update_existing: false }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'cannot be deleted by the operator' do
      delete :destroy, params: { id: seller_import.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(seller_import.reload).to be_persisted
    end
  end

  describe 'presets' do
    let(:preset) do
      Class.new(Spree::ImportPreset) do
        self.key = 'acme'
        self.import_type = 'Spree::Imports::Products'

        def self.detect(headers) = headers.include?('Acme Handle') ? 5 : 0
        def self.columns = { 'slug' => ['Acme Handle'] }
        def self.options = [{ name: 'currency', type: :currency, required: true, default: ->(import) { import.store.default_currency } }]
      end
    end

    around do |example|
      original = Spree.import_presets
      Spree.import_presets = [preset]
      example.run
    ensure
      Spree.import_presets = original
    end

    describe 'GET #presets' do
      it "lists the type's presets with their options" do
        get :presets, params: { type: 'products' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].first).to include('key' => 'acme', 'label' => 'Acme')
        option = json_response['data'].first['options'].first
        expect(option).to include('name' => 'currency', 'type' => 'currency', 'required' => true, 'default' => store.default_currency)
      end

      it 'refuses a caller who may not import the type' do
        allow(controller).to receive(:authorize_resource!).and_raise(CanCan::AccessDenied)

        get :presets, params: { type: 'products' }, as: :json

        expect(response).to have_http_status(:forbidden)
      end

      it 'refuses an unknown type' do
        get :presets, params: { type: 'nope' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    describe 'POST #create' do
      it 'detects the preset and maps its columns' do
        post :create, params: { type: 'products', attachment_signed_id: csv_signed_id("Acme Handle,sku,name,price\nmug,M-1,Mug,5\n") }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response).to include('preset' => 'acme', 'skip_events' => true, 'update_existing' => true,
                                         'options' => { 'currency' => store.default_currency })
        expect(json_response['mappings'].find { |mapping| mapping['schema_field'] == 'slug' }['file_column']).to eq('Acme Handle')
        expect(json_response['available_options'].pluck('name')).to eq(['currency'])
        expect(json_response['scan']).to include('status' => 'running')
      end

      it 'refuses an unknown preset' do
        post :create, params: { type: 'products', preset: 'nope', attachment_signed_id: csv_signed_id("slug\nmug\n") }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    describe 'PATCH #update' do
      before do
        csv = "Acme Handle,slug,sku,name,price\nmug,mug-2,M-1,Mug,5\n"
        post :create, params: { type: 'products', attachment_signed_id: csv_signed_id(csv) }, as: :json
      end

      let(:import) { Spree::Import.order(:created_at).last }

      it 'clears the preset and guesses the mapping again' do
        patch :update, params: { id: import.prefixed_id, preset: '' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).to include('preset' => nil, 'options' => {}, 'skip_events' => false)
        expect(json_response['mappings'].find { |mapping| mapping['schema_field'] == 'slug' }['file_column']).to eq('slug')
      end

      it 'saves mappings and options without starting the import' do
        patch :update, params: { id: import.prefixed_id, options: { currency: 'EUR' },
                                 mappings: [{ schema_field: 'slug', file_column: 'slug' }] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).to include('status' => 'mapping', 'options' => { 'currency' => 'EUR' })
        expect(import.mappings.find_by(schema_field: 'slug').file_column).to eq('slug')
      end

      it 'names the options still missing when the mapping is completed' do
        allow_any_instance_of(Spree::Import).to receive(:missing_options).and_return(['currency'])

        patch :complete_mapping, params: { id: import.prefixed_id, mappings: [{ schema_field: 'slug', file_column: 'slug' }] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details')).to eq('missing_options' => ['currency'])
      end

      it 'refuses an unknown currency' do
        patch :update, params: { id: import.prefixed_id, options: { currency: 'ZZZ' } }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'PATCH #retry_failed_rows' do
    before { product_import.update_columns(status: 'completed') }

    context 'with failed rows' do
      before do
        create(:import_row, import: product_import, row_number: 1, status: 'failed', validation_errors: 'boom')
      end

      it 're-enters processing and re-dispatches the rows' do
        expect {
          patch :retry_failed_rows, params: { id: product_import.prefixed_id }, as: :json
        }.to have_enqueued_job(Spree::Imports::ProcessJob)

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('processing')
      end
    end

    it 'returns 422 when there are no failed rows' do
      patch :retry_failed_rows, params: { id: product_import.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(product_import.reload.status).to eq('completed')
    end
  end

  describe 'GET #download' do
    it 'streams the originally uploaded CSV for auditing' do
      get :download, params: { id: product_import.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(response.content_type).to include('text/csv')
      expect(response.headers['Content-Disposition']).to include('products_import.csv')
      expect(response.body).to start_with('slug,')
    end

    it 'returns 404 for an unknown id' do
      get :download, params: { id: 'imp_unknown' }

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #template' do
    it 'returns a CSV header row for the type schema' do
      get :template, params: { type: 'products' }

      expect(response).to have_http_status(:ok)
      expect(response.content_type).to include('text/csv')
      expect(response.headers['Content-Disposition']).to include('products_import_template.csv')
      expect(response.body).to start_with('slug,sku,name,price')
    end

    it 'returns 422 for an unknown type' do
      get :template, params: { type: 'Spree::User' }

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'GET #example' do
    # Redirected rather than linked client-side: the URL is pinned to the
    # installed Spree version, which only the server knows. The import spec
    # covers which tag or branch that is.
    it 'redirects to the example CSV for the installed version' do
      get :example, params: { type: 'products' }

      expect(response).to have_http_status(:found)
      expect(response.location).to eq(Spree::Imports::Products.sample_csv_url)
    end

    it 'returns 404 for a type with no example file' do
      allow(Spree::Imports::Products).to receive(:sample_csv_url).and_return(nil)

      get :example, params: { type: 'products' }

      expect(response).to have_http_status(:not_found)
    end

    it 'returns 404 for an unknown type' do
      get :example, params: { type: 'Spree::User' }

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes a completed import' do
      product_import.update_columns(status: 'completed')

      expect {
        delete :destroy, params: { id: product_import.prefixed_id }, as: :json
      }.to change(Spree::Import, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    it 'refuses to delete a processing import' do
      product_import.update_columns(status: 'processing')

      delete :destroy, params: { id: product_import.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(product_import.reload).to be_present
    end
  end

  describe 'authentication' do
    context 'without any credential' do
      let(:headers) { {} }

      it 'returns 401 unauthorized' do
        get :index, as: :json
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with a secret API key' do
      let(:headers) { api_key_headers }
      let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: ['write_products'], created_by: admin_user) }

      it 'allows creating a Products import with write_products, attributed to the key creator' do
        post :create,
             params: {
               type: 'products',
               attachment_signed_id: csv_signed_id("slug,sku,name,price\nwidget,W-1,Widget,10.00\n")
             },
             as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Import.find_by_prefix_id(json_response['id']).user).to eq(admin_user)
      end

      it 'rejects creating a Customers import without write_customers' do
        post :create, params: { type: 'customers', attachment_signed_id: csv_signed_id("email\nx@y.com\n") }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_customers')
      end

      # Price lists have no scope of their own — their endpoints sit under
      # products, so a key that can write products can import prices.
      it 'gates price-list imports by the products scope' do
        price_list = create(:price_list, store: store)

        post :create,
             params: { type: 'price_list_prices', price_list_id: price_list.prefixed_id, attachment_signed_id: csv_signed_id("sku,price\nW-1,1\n") },
             as: :json

        expect(response).to have_http_status(:created)
      end

      it 'filters the index to import types the key can write' do
        customers_import = create(:customer_import, store: store, user: admin_user)

        get :index, as: :json

        ids = json_response['data'].map { |i| i['id'] }
        expect(ids).to include(product_import.prefixed_id)
        expect(ids).not_to include(customers_import.prefixed_id)
      end

      it 'hides imports of unwritable types from member actions' do
        customers_import = create(:customer_import, store: store, user: admin_user)

        get :show, params: { id: customers_import.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end

      context 'when the key has no admin creator' do
        let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: ['write_products']) }

        it 'rejects create with a user presence error' do
          post :create,
               params: {
                 type: 'products',
                 attachment_signed_id: csv_signed_id("slug,sku,name,price\nwidget,W-1,Widget,10.00\n")
               },
               as: :json

          expect(response).to have_http_status(:unprocessable_content)
        end
      end
    end
  end
end
