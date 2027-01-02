require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Companies::RolesController, type: :controller do
  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, params: { company_id: company.prefixed_id }, as: :json }

    # An Admin may give both seeded roles.
    it_behaves_like 'a list without N+1 queries' do
      let!(:records) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
    end
  end

  it 'lists the roles an Admin may give' do
    Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].pluck('name')).to contain_exactly('admin', 'buyer')
    expect(json_response['data'].find { |row| row['name'] == 'buyer' }['permissions']).to include('write_company_carts')
  end

  it 'leaves out roles holding keys the caller lacks' do
    manager = company.roles.create!(name: 'member manager', permissions: %w[write_company_members])
    Spree::CompanyMembership.create!(company: company, customer: user, role: manager)

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(json_response['data'].pluck('name')).to contain_exactly('member manager')
  end

  it 'is forbidden to a Buyer' do
    Spree::CompanyMembership.create!(company: company, customer: user)

    get :index, params: { company_id: company.prefixed_id }, as: :json

    expect(response).to have_http_status(:forbidden)
  end
end
