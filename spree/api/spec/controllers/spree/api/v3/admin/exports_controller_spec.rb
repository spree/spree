require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::ExportsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  before { request.headers.merge!(headers) }

  let!(:product_export) do
    Spree::Export.create!(format: 'csv', type: 'Spree::Exports::Products', store: store, user: admin_user)
  end

  describe 'GET #index' do
    subject { get :index, as: :json }

    it 'returns exports for the current store' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |e| e['id'] }).to include(product_export.prefixed_id)
    end

    it 'omits exports from other stores' do
      other_store = spree_stores(:other)
      Spree::Export.create!(format: 'csv', type: 'Spree::Exports::Products', store: other_store, user: admin_user)

      subject
      ids = json_response['data'].map { |e| e['id'] }
      expect(ids).to contain_exactly(product_export.prefixed_id)
    end

    context 'filtering by type' do
      let!(:orders_export) do
        Spree::Export.create!(
          format: 'csv',
          type: 'Spree::Exports::Orders',
          store: store,
          user: admin_user
        )
      end

      it 'takes the same shorthand the response carries' do
        get :index, params: { q: { type_eq: 'orders' } }, as: :json

        expect(json_response['data'].map { |e| e['id'] }).to contain_exactly(orders_export.prefixed_id)
      end

      it 'takes a list of shorthands' do
        get :index, params: { q: { type_in: %w[orders products] } }, as: :json

        expect(json_response['data'].map { |e| e['id'] }).to contain_exactly(orders_export.prefixed_id, product_export.prefixed_id)
      end

      it 'takes the indexed list form' do
        get :index, params: { q: { type_in: { '0' => 'orders' } } }

        expect(json_response['data'].map { |e| e['id'] }).to contain_exactly(orders_export.prefixed_id)
      end

      it 'takes a shorthand inside a filter group' do
        get :index, params: { q: { g: { '0' => { type_eq: 'orders' } } } }

        expect(json_response['data'].map { |e| e['id'] }).to contain_exactly(orders_export.prefixed_id)
      end
    end

    it 'serializes status fields' do
      subject
      row = json_response['data'].find { |e| e['id'] == product_export.prefixed_id }

      expect(row).to include('done' => false, 'download_url' => nil)
      expect(row['type']).to eq('products')
      expect(row['format']).to eq('csv')
    end
  end

  describe 'GET #show' do
    subject { get :show, params: { id: product_export.prefixed_id }, as: :json }

    it 'returns the export' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(product_export.prefixed_id)
      expect(json_response['done']).to eq(false)
    end

    context 'when the export has a generated attachment' do
      before do
        product_export.attachment.attach(
          io: StringIO.new("name,sku\nFoo,FOO-1\n"),
          filename: 'products.csv',
          content_type: 'text/csv'
        )
      end

      it 'reports done with filename and byte_size' do
        subject

        expect(response).to have_http_status(:ok)
        expect(json_response['done']).to eq(true)
        expect(json_response['filename']).to eq('products.csv')
        expect(json_response['byte_size']).to be > 0
      end

      it 'exposes download_url as the API download endpoint path' do
        subject

        expect(json_response['download_url']).to eq(
          "/api/v3/admin/exports/#{product_export.prefixed_id}/download"
        )
      end
    end

    it 'returns 404 for an unknown id' do
      get :show, params: { id: 'exp_unknown' }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates a Products export with a Ransack search_params hash' do
      expect {
        post :create,
             params: {
               type: 'products',
               search_params: { name_cont: 'shirt' }
             },
             as: :json
      }.to change(Spree::Export, :count).by(1)

      expect(response).to have_http_status(:created)
      created = Spree::Export.find_by_prefix_id(json_response['id'])
      expect(created).to be_a(Spree::Exports::Products)
      expect(created.user).to eq(admin_user)
      expect(created.store).to eq(store)
      # Model normalizes the hash to a JSON string before persistence
      expect(JSON.parse(created.search_params.to_s)).to eq('name_cont' => 'shirt')
    end

    context 'for a price list' do
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', store: store) }

      it 'creates the export filtered to the list' do
        post :create, params: { type: 'price_list_prices', search_params: { price_list_id_eq: price_list.prefixed_id } }, as: :json

        expect(response).to have_http_status(:created)
        created = Spree::Export.find_by_prefix_id(json_response['id'])
        expect(created).to be_a(Spree::Exports::PriceListPrices)
        expect(created.price_list).to eq(price_list)
      end

      it 'is refused without a list of this store' do
        foreign = Spree::PriceList.create!(name: 'Price List 2', store: spree_stores(:other))

        post :create, params: { type: 'price_list_prices', search_params: { price_list_id_eq: foreign.prefixed_id } }, as: :json
        expect(response).to have_http_status(:unprocessable_content)

        post :create, params: { type: 'price_list_prices', record_selection: 'all' }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it 'creates an Orders export' do
      post :create, params: { type: 'orders' }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Export.find_by_prefix_id(json_response['id'])).to be_a(Spree::Exports::Orders)
    end

    it 'creates a Customers export' do
      post :create, params: { type: 'customers' }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Export.find_by_prefix_id(json_response['id'])).to be_a(Spree::Exports::Customers)
    end

    context 'with a results_url' do
      it 'stores it when it matches an allowed origin' do
        Spree::AllowedOrigin.create!(store: store, origin: 'https://admin.example.com')

        post :create,
             params: {
               type: 'products',
               results_url: 'https://admin.example.com/store_abc/exports'
             },
             as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Export.find_by_prefix_id(json_response['id']).results_url)
          .to eq('https://admin.example.com/store_abc/exports')
      end

      it 'silently drops it when it does not match an allowed origin' do
        post :create,
             params: {
               type: 'products',
               results_url: 'https://evil.example.com/phish'
             },
             as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::Export.find_by_prefix_id(json_response['id']).results_url).to be_nil
      end
    end

    it 'clears search_params when record_selection is "all"' do
      post :create,
           params: {
             type: 'products',
             record_selection: 'all',
             search_params: { name_cont: 'shirt' }
           },
           as: :json

      expect(response).to have_http_status(:created)
      created = Spree::Export.find_by_prefix_id(json_response['id'])
      expect(created.search_params).to be_blank
    end

    it 'rejects unregistered export types' do
      post :create, params: { type: 'Spree::User' }, as: :json

      # Falls back to Spree::Export which fails the `type: presence` validation
      expect(response).to have_http_status(:unprocessable_content)
    end

  end

  describe 'GET #download' do
    subject { get :download, params: { id: product_export.prefixed_id }, as: :json }

    context 'when the export is not done yet' do
      it 'returns 422 with export_not_ready code' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'code')).to eq('export_not_ready')
      end
    end

    context 'when the export is done' do
      before do
        product_export.attachment.attach(
          io: StringIO.new("name,sku\nFoo,FOO-1\n"),
          filename: 'products.csv',
          content_type: 'text/csv'
        )
      end

      it 'streams the CSV with attachment disposition' do
        subject

        expect(response).to have_http_status(:ok)
        expect(response.content_type).to include('text/csv')
        expect(response.headers['Content-Disposition']).to include('attachment')
        expect(response.headers['Content-Disposition']).to include('products.csv')
        expect(response.body).to eq("name,sku\nFoo,FOO-1\n")
      end
    end

    it 'returns 404 for an unknown id' do
      get :download, params: { id: 'exp_unknown' }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE #destroy' do
    subject { delete :destroy, params: { id: product_export.prefixed_id }, as: :json }

    it 'deletes the export' do
      product_export # touch let!
      expect { subject }.to change(Spree::Export, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end

    context 'with a key that may only read products' do
      let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: %w[read_products]).plaintext_token } }

      it 'refuses to delete the export' do
        product_export
        expect { subject }.not_to change(Spree::Export, :count)
        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_products')
      end
    end
  end

  describe 'authentication' do
    context 'without any credential' do
      let(:headers) { {} }
      subject { get :index, as: :json }

      it 'returns 401 unauthorized' do
        subject
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with a secret API key' do
      let(:headers) { api_key_headers }
      # Scopes are fixed at creation (see Spree::ApiKey), so set them on the key
      # rather than mutating after the fact.
      let(:secret_api_key) { create_api_key(name: 'API key 1', store: store, scopes: ['read_products']) }

      # No standalone exports scope — each export type is gated by the read
      # scope of the exported resource (Spree::Export.required_scope), so a
      # key can never export data it couldn't read through the API.
      it 'allows creating a Products export with read_products' do
        post :create, params: { type: 'products' }, as: :json
        expect(response).to have_http_status(:created)
      end

      # An export runs its filter later, in a job that knows no caller.
      it 'refuses an export filtered through records the key cannot read' do
        expect {
          post :create, params: { type: 'products', search_params: { seller_contact_email_start: 'a' } }, as: :json
        }.not_to change(Spree::Export, :count)

        expect(response).to have_http_status(:forbidden)
      end

      it 'creates an export filtered on what the key can read' do
        post :create, params: { type: 'products', search_params: { name_cont: 'shirt', out_of_stock: true } }, as: :json

        expect(response).to have_http_status(:created)
      end

      it 'creates an export of every record, which drops the filter sent with it' do
        post :create, params: { type: 'products', record_selection: 'all', search_params: { seller_contact_email_start: 'a' } }, as: :json

        expect(response).to have_http_status(:created)
      end

      it 'rejects creating a Customers export without read_customers' do
        post :create, params: { type: 'customers' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('read_customers')
      end

      it 'gates price-list exports by the products scope' do
        price_list = Spree::PriceList.create!(name: 'Price List 3', store: store)

        post :create, params: { type: 'price_list_prices', search_params: { price_list_id_eq: price_list.prefixed_id } }, as: :json

        expect(response).to have_http_status(:created)
      end

      it 'filters the index to export types the key can read' do
        customers_export = Spree::Export.create!(format: 'csv', type: 'Spree::Exports::Customers', store: store, user: admin_user)

        get :index, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |e| e['id'] }
        expect(ids).to include(product_export.prefixed_id)
        expect(ids).not_to include(customers_export.prefixed_id)
      end

      it 'hides exports of unreadable types from member actions' do
        customers_export = Spree::Export.create!(format: 'csv', type: 'Spree::Exports::Customers', store: store, user: admin_user)

        get :show, params: { id: customers_export.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end

      it 'allows downloading an export of a readable type' do
        product_export.attachment.attach(
          io: StringIO.new("name,sku\n"), filename: 'products.csv', content_type: 'text/csv'
        )

        get :download, params: { id: product_export.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
      end

      # An admin who reads payouts makes an invoices export with commission
      # invoices in it. The file is the store's, so a key that reads orders
      # but not payouts must not get it.
      context 'with an invoices export that holds commission invoices' do
        let(:secret_api_key) { create_api_key(name: 'API key 2', store: store, scopes: ['read_orders']) }
        let(:invoices_export) { Spree::Exports::Invoices.create!(store: store, user: admin_user) }

        before do
          invoices_export.attachment.attach(io: StringIO.new("Number\n"), filename: 'invoices.csv', content_type: 'text/csv')
        end

        it 'refuses the download without read_payouts' do
          expect(invoices_export.reload.preferred_includes_commission_invoices).to be(true)

          get :download, params: { id: invoices_export.prefixed_id }, as: :json

          expect(response).to have_http_status(:forbidden)
        end

        context 'when the key also reads payouts' do
          let(:secret_api_key) { create_api_key(name: 'API key 3', store: store, scopes: %w[read_orders read_payouts]) }

          it 'allows the download' do
            get :download, params: { id: invoices_export.prefixed_id }, as: :json

            expect(response).to have_http_status(:ok)
          end
        end
      end

      context 'with an orders key filtering through the customer' do
        let(:secret_api_key) { create_api_key(name: 'Scoped key', store: store, scopes: ['read_orders']) }

        it 'drops the filter the orders list would ignore' do
          post :create, params: {
            type: 'orders', search_params: { status_eq: 'complete', customer_email_start: 'a' }
          }, as: :json

          expect(response).to have_http_status(:created)
          created = Spree::Export.find_by_prefix_id!(json_response['id'])
          expect(JSON.parse(created.search_params.to_s)).to eq('status_eq' => 'complete')
        end
      end

      context 'with a promotions-scoped key' do
        let(:secret_api_key) { create_api_key(name: 'API key 4', store: store, scopes: ['read_promotions']) }

        it 'gates coupon-code exports by the promotions scope' do
          post :create, params: { type: 'coupon_codes' }, as: :json
          expect(response).to have_http_status(:created)
        end
      end
    end

    # An OAuth grant authenticates as the staff member who approved it, so the
    # model's ability check sees their whole role. A report export reads
    # whatever its query breaks down by, so it is held to the grant's
    # per-member scopes, as POST /reporting/query is.
    context 'with a delegated credential granting reports and orders only' do
      # An OAuth request carries the bearer token alone. The shared context
      # also sends a full-scope secret key, which the key gate would check
      # instead of the grant.
      let(:headers) { { 'Authorization' => "Bearer #{admin_jwt_token}" } }

      before do
        allow(controller).to receive(:current_oauth_token).and_return(
          instance_double(Spree::OauthAccessToken, scopes: Doorkeeper::OAuth::Scopes.from_array(%w[read_reports read_orders]))
        )
      end

      def report_params(dimensions)
        { type: 'report', search_params: { query: { metrics: %w[total_sales], dimensions: dimensions } } }
      end

      it 'creates a report export over order data' do
        post :create, params: report_params(%w[channel]), as: :json

        expect(response).to have_http_status(:created)
      end

      it 'refuses a report export broken down by customer' do
        expect { post :create, params: report_params(%w[customer]), as: :json }.not_to change(Spree::Export, :count)

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scopes']).to eq(%w[read_customers])
      end

      it 'refuses to download a report export broken down by customer' do
        export = Spree::Export.create!(
          format: 'csv',
          type: 'Spree::Exports::Report',
          store: store,
          user: admin_user,
          search_params: { query: { metrics: %w[total_sales], dimensions: %w[customer] } }.to_json
        )
        export.attachment.attach(io: StringIO.new("Customer,Total sales\n"), filename: 'report.csv', content_type: 'text/csv')

        get :download, params: { id: export.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scopes']).to eq(%w[read_customers])
      end

      it 'refuses to download a report export whose query no longer resolves' do
        export = Spree::Export.create!(
          format: 'csv',
          type: 'Spree::Exports::Report',
          store: store,
          user: admin_user,
          search_params: { query: { metrics: %w[total_sales], dimensions: %w[channel] } }.to_json
        )
        # Stored before an extension removed the dimension: written past
        # validation, which refuses such a query on create.
        export.update_column(:search_params, { query: { metrics: %w[total_sales], dimensions: %w[removed_dimension] } }.to_json)
        export.attachment.attach(io: StringIO.new("Removed,Total sales\n"), filename: 'report.csv', content_type: 'text/csv')

        get :download, params: { id: export.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
      end

      # A host app's ability class need not expose catalog keys; the grant
      # still narrows what the token may read.
      context 'when the ability class exposes no permission keys' do
        before do
          allow_any_instance_of(Spree.ability_class).to receive(:respond_to?).and_wrap_original do |original, name, *args|
            name.to_sym == :permission_keys ? false : original.call(name, *args)
          end
        end

        it 'still refuses a report export broken down by customer' do
          post :create, params: report_params(%w[customer]), as: :json

          expect(response).to have_http_status(:forbidden)
          expect(json_response['error']['details']['required_scopes']).to eq(%w[read_customers])
        end

        it "still refuses an export type the grant's scopes do not cover" do
          post :create, params: { type: 'customers' }, as: :json

          expect(response).to have_http_status(:forbidden)
          expect(json_response['error']['details']['required_permission']).to eq('read_customers')
        end
      end
    end
  end
end
