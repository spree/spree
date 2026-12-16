require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::ImportsController, type: :controller do
  render_views

  include_context 'API v3 Seller'

  let(:other_seller) { create(:seller, :approved, store: store) }

  before do
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'GET #index' do
    let!(:mine) { create(:product_import, store: store, seller: seller, user: seller_user) }
    let!(:theirs) { create(:product_import, store: store, seller: other_seller, user: seller_user) }
    let!(:operators) { create(:product_import, store: store, user: seller_user) }

    it "lists only this seller's imports" do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to contain_exactly(mine.prefixed_id)
    end
  end

  describe 'GET #show' do
    let!(:theirs) { create(:product_import, store: store, seller: other_seller, user: seller_user) }

    # 404 rather than 403: the caller cannot tell whether the id exists.
    it "404s on another seller's import" do
      get :show, params: { id: theirs.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    # Proves the catalog reaches Spree::Import: this role holds exactly
    # `write_products`, so a subject list without the import models would pass
    # the key gate and then be refused by CanCanCan.
    it 'creates an import owned by the seller' do
      post :create, params: { type: 'products' }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Import.last.owner).to eq(seller)
    end

    it 'refuses a type that is not a seller\'s to run' do
      post :create, params: { type: 'customers' }, as: :json

      expect(response).not_to have_http_status(:created)
      expect(Spree::Imports::Customers.count).to eq(0)
    end
  end

  describe 'presets' do
    let(:csv) { "Handle,Title,Variant SKU,Variant Price,Status\nmug,Mug,M-1,5,active\n" }

    def csv_signed_id(content)
      ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: 'products_export.csv', content_type: 'text/csv').signed_id
    end

    describe 'GET #presets' do
      it 'lists the Shopify products export with its options' do
        get :presets, params: { type: 'products' }, as: :json

        expect(response).to have_http_status(:ok)
        shopify = json_response['data'].find { |preset| preset['key'] == 'shopify' }
        expect(shopify['options'].pluck('name')).to include('currency')
      end

      it 'refuses a type that is not a seller\'s to run' do
        get :presets, params: { type: 'customers' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    describe 'POST #create with a preset' do
      it 'maps the file with the preset and keeps events on' do
        post :create, params: { type: 'products', preset: 'shopify', attachment_signed_id: csv_signed_id(csv) }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response).to include('preset' => 'shopify', 'status' => 'mapping')
        expect(json_response).not_to have_key('skip_events')
        expect(Spree::Import.last.preferred_skip_events).to be(false)
        expect(json_response['mappings'].find { |mapping| mapping['schema_field'] == 'slug' }['file_column']).to eq('Handle')
      end
    end

    describe 'PATCH #update' do
      before do
        post :create, params: { type: 'products', preset: 'shopify', attachment_signed_id: csv_signed_id(csv) }, as: :json
      end

      let(:import) { Spree::Import.order(:created_at).last }

      it 'saves options, the switch and mappings without starting the import' do
        patch :update, params: { id: import.prefixed_id, options: { currency: 'EUR' }, update_existing: false,
                                 mappings: [{ schema_field: 'name', file_column: 'Title' }] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).to include('status' => 'mapping', 'update_existing' => false, 'options' => include('currency' => 'EUR'))
        expect(json_response).to include('scan')
      end

      # The marketplace's webhooks and syncs are not the seller's to silence.
      it 'ignores skip_events' do
        patch :update, params: { id: import.prefixed_id, skip_events: true }, as: :json

        expect(response).to have_http_status(:ok)
        expect(import.reload.preferred_skip_events).to be(false)
      end

      it "404s on another seller's import" do
        theirs = create(:product_import, store: store, seller: other_seller, user: seller_user, status: 'mapping')

        patch :update, params: { id: theirs.prefixed_id, update_existing: false }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'GET #template' do
    it 'serves the products template' do
      get :template, params: { type: 'products' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('slug')
    end

    # A seller's import writes no custom fields, so their template offers none.
    it 'offers no custom field columns' do
      create(:custom_field_definition, store: store, resource_type: 'Spree::Product', namespace: 'internal', key: 'margin')

      get :template, params: { type: 'products' }, as: :json

      expect(response.body).not_to include('custom_field.')
    end

    it '422s for a type outside the seller allowlist' do
      get :template, params: { type: 'customers' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
