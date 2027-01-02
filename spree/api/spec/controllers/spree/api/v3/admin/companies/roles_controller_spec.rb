require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Companies::RolesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, params: { company_id: company.prefixed_id }, as: :json }

    # Every company is seeded with two roles.
    it_behaves_like 'a list without N+1 queries'
  end

  it "lists the company's roles" do
    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].pluck('name')).to contain_exactly('admin', 'buyer')
    expect(json_response['data'].first['id']).to start_with('crole_')
  end

  it 'creates the seeded roles a company inserted without callbacks lacks' do
    company.roles.delete_all

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(json_response['data'].pluck('name')).to contain_exactly('admin', 'buyer')
  end

  it '404s under another store company' do
    get :index, params: { company_id: Spree::Company.create!(
      name: 'Acme Corp 2',
      store: spree_stores(:other)
    ).prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
