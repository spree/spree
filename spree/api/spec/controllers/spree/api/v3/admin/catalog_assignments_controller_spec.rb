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

  describe 'DELETE #destroy' do
    it 'withdraws the catalog from the audience' do
      delete :destroy, params: { id: assignment.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(catalog.catalog_assignments.reload).to be_empty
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
