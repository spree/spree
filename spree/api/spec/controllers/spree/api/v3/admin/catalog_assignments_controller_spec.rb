require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CatalogAssignmentsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
  let!(:assignment) do
    Spree::CatalogAssignment.create!(
      assignable: Spree::Company.create!(name: 'Acme Corp 1'),
      catalog: catalog
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #show' do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }

    context 'with a key that may read products but not customers' do
      let(:scopes) { %w[read_products] }

      it 'leaves out the audience name' do
        get :show, params: { id: assignment.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['assignable_id']).to eq(assignment.assignable.prefixed_id)
        expect(json_response['assignable_name']).to be_nil
      end
    end

    context 'with a key that may read products and customers' do
      let(:scopes) { %w[read_products read_customers] }

      it 'names the audience' do
        get :show, params: { id: assignment.prefixed_id }, as: :json

        expect(json_response['assignable_name']).to eq(assignment.assignable.name)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'withdraws the catalog from the audience' do
      delete :destroy, params: { id: assignment.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(catalog.catalog_assignments.reload).to be_empty
    end

    context 'with a key that may manage products but not read customers' do
      let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: %w[write_products]).plaintext_token } }

      it 'refuses to withdraw the catalog' do
        delete :destroy, params: { id: assignment.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(catalog.catalog_assignments.reload).to eq([assignment])
      end
    end

    it '404s an audience the caller may not see' do
      ability = Object.new.extend(CanCan::Ability)
      ability.can :manage, Spree::CatalogAssignment
      allow_any_instance_of(described_class).to receive(:current_ability).and_return(ability)

      delete :destroy, params: { id: assignment.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(catalog.catalog_assignments.reload).to eq([assignment])
    end

    it '404s an assignment of another store catalog' do
      foreign = Spree::CatalogAssignment.create!(
        assignable: Spree::Company.create!(name: 'Acme Corp 2', store: spree_stores(:other)),
        catalog: Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: spree_stores(:other))
      )

      delete :destroy, params: { id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
