require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::TagsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin'

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    context 'authenticated as an admin (JWT)' do
      let(:headers) { bearer_headers }

      let!(:tagged_product) { spree_products(:shirt).tap { |product| product.update!(tag_list: ['summer']) } }

      it 'returns matching tag names for the type' do
        get :index, params: { taggable_type: 'product' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |t| t['name'] }).to include('summer')
      end

      it 'rejects an unregistered taggable type' do
        get :index, params: { taggable_type: 'secret' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end

      it 'rejects a Ruby class name' do
        get :index, params: { taggable_type: 'Spree::Product' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to include('product')
      end
    end

    context 'order tag vocabulary is store-scoped' do
      let(:headers) { bearer_headers }

      let(:other_store) { spree_stores(:other) }
      let!(:own_order) { Spree::Order.create!(email: 'buyer@example.com', store: store, tag_list: ['vip']) }
      let!(:foreign_order) { Spree::Order.create!(email: 'buyer@example.com', store: other_store, tag_list: ['fraud-watch']) }

      it 'excludes another store\'s order tags' do
        get :index, params: { taggable_type: 'order' }, as: :json

        names = json_response['data'].map { |t| t['name'] }
        expect(names).to include('vip')
        expect(names).not_to include('fraud-watch')
      end
    end

    context 'product tag vocabulary is store-scoped' do
      let(:headers) { bearer_headers }

      let(:other_store) { spree_stores(:other) }
      let!(:own_product) { spree_products(:shirt).tap { |product| product.update!(tag_list: ['bestseller']) } }
      let!(:foreign_product) do
        Spree::Product.create!(
          name: 'Product 1',
          sku: 'PRODUCT-1',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: other_store,
          tag_list: ['clearance']
        )
      end

      it 'excludes another store\'s product tags' do
        get :index, params: { taggable_type: 'product' }, as: :json

        names = json_response['data'].map { |t| t['name'] }
        expect(names).to include('bestseller')
        expect(names).not_to include('clearance')
      end

      it 'includes tags added in bulk' do
        Spree::Tags::BulkAdd.call(tag_names: ['bulk-added'], records: Spree::Product.where(id: own_product.id))

        get :index, params: { taggable_type: 'product' }, as: :json

        expect(json_response['data'].map { |t| t['name'] }).to include('bulk-added')
      end
    end

    context 'a taggable that declares a store tenant' do
      let(:headers) { bearer_headers }

      let(:other_store) { spree_stores(:other) }
      let!(:own_user) do
        Spree.customer_class.create!(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          tag_list: ['newsletter']
        )
      end
      let!(:foreign_user) do
        Spree.customer_class.create!(
          email: 'customer2@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          tag_list: ['wholesale']
        )
      end

      before do
        own_user.taggings.update_all(tenant: store.id.to_s)
        foreign_user.taggings.update_all(tenant: other_store.id.to_s)
        allow(Spree.customer_class).to receive(:tenant_column).and_return(:store_id)
      end

      it 'bounds its vocabulary to the current store' do
        get :index, params: { taggable_type: Spree.customer_class.api_type }, as: :json

        names = json_response['data'].map { |t| t['name'] }
        expect(names).to include('newsletter')
        expect(names).not_to include('wholesale')
      end
    end

    describe 'API-key scope enforcement' do
      let(:headers) { { 'x-spree-api-key' => api_key.plaintext_token } }
      let!(:tagged_user) do
        Spree.customer_class.create!(
          email: 'customer3@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          tag_list: ['vip']
        )
      end

      context 'with a key lacking read_customers' do
        let(:api_key) do
          Spree::ApiKey.create!(
            name: 'API key 1',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: ['read_products']
          )
        end

        it 'forbids listing customer tags' do
          get :index, params: { taggable_type: Spree.customer_class.api_type }, as: :json

          expect(response).to have_http_status(:forbidden)
          expect(json_response['error']['details']['required_scope']).to eq('read_customers')
        end
      end

      context 'with a key holding read_customers' do
        let(:api_key) do
          Spree::ApiKey.create!(
            name: 'API key 2',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: ['read_customers']
          )
        end

        it 'allows listing customer tags' do
          get :index, params: { taggable_type: Spree.customer_class.api_type }, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_response['data'].map { |t| t['name'] }).to include('vip')
        end
      end
    end
  end
end
