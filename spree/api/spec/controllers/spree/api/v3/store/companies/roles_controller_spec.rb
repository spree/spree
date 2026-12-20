require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Companies::RolesController, type: :controller do
  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { create(:company, store: store) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, params: { company_id: company.prefixed_id }, as: :json }

    # An Admin may give both built-in roles.
    it_behaves_like 'a list without N+1 queries' do
      let!(:records) { create(:company_membership, :admin, company: company, customer: user) }
    end
  end

  it 'lists the roles an Admin may give' do
    create(:company_membership, :admin, company: company, customer: user)

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].pluck('name')).to contain_exactly('admin', 'buyer')
    expect(json_response['data'].find { |row| row['name'] == 'buyer' }['permissions']).to include('write_company_carts')
  end

  it 'leaves out roles holding keys the caller lacks' do
    manager = company.roles.create!(name: 'member manager', permissions: %w[write_company_members])
    create(:company_membership, company: company, customer: user, role: manager)

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(json_response['data'].pluck('name')).to contain_exactly('member manager')
  end

  it 'is forbidden to a Buyer' do
    create(:company_membership, company: company, customer: user)

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(response).to have_http_status(:forbidden)
  end
end
