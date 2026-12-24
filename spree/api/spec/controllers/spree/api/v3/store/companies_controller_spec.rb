require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::CompaniesController, type: :controller do
  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial') }
  let(:division) { Spree::Company.create!(store: store, kind: 'division', parent: company, name: 'Berlin') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it_behaves_like 'a list without N+1 queries' do
      let!(:records) do
        Spree::CompanyMembership.create!(company: company, customer: user)
        Array.new(2) { Spree::Company.create!(name: "Acme Corp #{SecureRandom.hex(3)}", store: store, kind: 'division', parent: company) }
      end
    end

    it 'lists every node the caller has standing over, with their permissions' do
      Spree::CompanyMembership.create!(company: company, customer: user)
      division
      Spree::Company.create!(name: 'Acme Corp 4', store: store)

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to contain_exactly(company.prefixed_id, division.prefixed_id)
      expect(json_response['data'].first['permissions']).to include('write_company_carts')
      expect(json_response['data'].first['permissions']).not_to include('write_company_members')
    end

    it 'leaves custom fields out without the key to read the profile' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_1',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Company',
        store: store
      )
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: company,
        custom_field_definition: definition,
        value: 'Gold'
      )
      membership = Spree::CompanyMembership.create!(company: company, customer: user)

      get :index, params: { expand: 'custom_fields' }, as: :json
      expect(json_response['data'].sole['custom_fields'].pluck('value')).to eq(['Gold'])

      membership.update!(role: company.roles.create!(name: 'purchaser', permissions: %w[write_company_carts]))
      get :index, params: { expand: 'custom_fields' }, as: :json
      expect(json_response['data'].sole).to include('name' => company.name)
      expect(json_response['data'].sole).not_to have_key('custom_fields')
    end

    it 'filters by parent' do
      Spree::CompanyMembership.create!(company: company, customer: user)
      division

      get :index, params: { q: { parent_id_eq: company.prefixed_id } }, as: :json

      expect(json_response['data'].pluck('id')).to contain_exactly(division.prefixed_id)
    end

    it 'runs a fixed number of queries however many nodes there are' do
      Spree::CompanyMembership.create!(company: company, customer: user)
      division
      count_queries = lambda do
        queries = 0
        counter = ->(*, payload) { queries += 1 unless payload[:name] == 'SCHEMA' || payload[:cached] }
        # Without the query cache, which one request here would fill for the next.
        ActiveRecord::Base.uncached do
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { get :index, as: :json }
        end
        queries
      end

      count_queries.call # warms per-process caches
      baseline = count_queries.call
      3.times { |index| Spree::Company.create!(store: store, kind: 'division', parent: company, name: "Division #{index}") }

      expect(count_queries.call).to eq(baseline)
    end
  end

  describe 'GET #show' do
    it 'returns a node the member has standing over, with its ancestor path and permissions' do
      Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)

      get :show, params: { id: division.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('Berlin')
      expect(json_response['kind']).to eq('division')
      expect(json_response['ancestors'].map { |a| a['name'] }).to eq(['Acme Industrial'])
      expect(json_response['permissions']).to include('write_company_members', 'read_company_orders')
    end

    it 'is forbidden to a member whose role cannot read the profile' do
      role = company.roles.create!(name: 'buyer only', permissions: %w[write_company_carts])
      Spree::CompanyMembership.create!(company: company, customer: user, role: role)

      get :show, params: { id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it '404s a node the member has no standing over' do
      get :show, params: { id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it '404s an ancestor of the membership node' do
      Spree::CompanyMembership.create!(company: division, customer: user)

      get :show, params: { id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it '401s a guest' do
      request.headers['Authorization'] = nil

      get :show, params: { id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'PATCH #update' do
    it 'lets an Admin rename the node' do
      Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)

      patch :update, params: { id: company.prefixed_id, name: 'Acme Global' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(company.reload.name).to eq('Acme Global')
    end

    it 'is forbidden to a Buyer' do
      Spree::CompanyMembership.create!(company: company, customer: user)

      patch :update, params: { id: company.prefixed_id, name: 'Acme Global' }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(company.reload.name).to eq('Acme Industrial')
    end

    it 'never lets a member re-parent or retype the node' do
      Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)
      other_root = Spree::Company.create!(name: 'Acme Corp 6', store: store)

      patch :update, params: { id: division.prefixed_id, parent_id: other_root.prefixed_id, kind: 'company' }, as: :json

      expect(division.reload.parent).to eq(company)
      expect(division.kind).to eq('division')
    end
  end
end
