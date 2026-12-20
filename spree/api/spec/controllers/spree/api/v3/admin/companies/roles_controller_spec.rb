require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Companies::RolesController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) { create(:company, store: store) }

  before { request.headers.merge!(headers) }

  it "lists the company's roles" do
    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].pluck('name')).to contain_exactly('admin', 'buyer')
    expect(json_response['data'].first['id']).to start_with('crole_')
  end

  it '404s under another store company' do
    get :index, params: { company_id: create(:company, store: create(:store)).prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
