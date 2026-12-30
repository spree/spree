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
      definition = create_custom_field_definition(
        key: 'custom_field_1',
        label: 'Custom Field',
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

    context 'when the company waits for its registrant to confirm their email' do
      let(:registrant) { create_customer(email: 'registrant@example.com') }
      let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial', status: 'active', registered_by: registrant) }

      before do
        stub_store_preferences(require_customer_email_confirmation: true)
        Spree::CompanyMembership.create!(company: company, customer: registrant, role: company.admin_role)
      end

      it 'says so to the registrant while confirming would let it trade' do
        request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(registrant)}"

        get :show, params: { id: company.prefixed_id }, as: :json
        expect(json_response).to include('status' => 'active', 'awaiting_email_confirmation' => true)

        # A division can't trade while the company above it waits.
        nested = Spree::Company.create!(store: store, kind: 'division', parent: division, name: 'Mitte')
        get :index, as: :json
        expect(json_response['data'].to_h { |row| [row['id'], row['awaiting_email_confirmation']] }).
          to eq([company, division, nested].to_h { |node| [node.prefixed_id, true] })

        company.update!(status: 'suspended')
        get :show, params: { id: division.prefixed_id }, as: :json
        expect(json_response['awaiting_email_confirmation']).to be(false)

        company.update!(status: 'active')
        registrant.update!(email_confirmed_at: Time.current)
        get :show, params: { id: company.prefixed_id }, as: :json
        expect(json_response['awaiting_email_confirmation']).to be(false)
      end

      it 'does not tell a colleague' do
        Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)

        get :show, params: { id: company.prefixed_id }, as: :json

        expect(json_response['awaiting_email_confirmation']).to be(false)
      end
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

    context 'with custom fields' do
      let!(:industry) do
        create_custom_field_definition(
          resource_type: 'Spree::Company',
          label: 'Industry',
          store: store,
          namespace: 'profile',
          key: 'industry',
          storefront_writable: true,
          validations: { required: true }
        )
      end

      before { company.set_custom_field('profile.industry', 'Construction') }

      def update_industry(value)
        patch :update, params: { id: company.prefixed_id, custom_fields: [{ key: 'profile.industry', value: value }],
                                 expand: 'custom_fields' }, as: :json
      end

      it 'lets an Admin change them' do
        Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)

        update_industry('Retail')

        expect(response).to have_http_status(:ok)
        expect(json_response['custom_fields']).to contain_exactly(a_hash_including('key' => 'profile.industry', 'value' => 'Retail'))
      end

      it 'refuses to blank a required one' do
        Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)

        update_industry('')

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details')).to eq('custom_fields.profile.industry' => ["can't be blank"])
        expect(company.reload.get_custom_field('profile.industry').value).to eq('Construction')
      end

      it 'is forbidden to a Buyer' do
        Spree::CompanyMembership.create!(company: company, customer: user)

        update_industry('Retail')

        expect(response).to have_http_status(:forbidden)
        expect(company.reload.get_custom_field('profile.industry').value).to eq('Construction')
      end
    end

    it 'never lets a member re-parent or retype the node' do
      Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)
      other_root = Spree::Company.create!(name: 'Acme Corp 6', store: store)

      patch :update, params: { id: division.prefixed_id, parent_id: other_root.prefixed_id, kind: 'company' }, as: :json

      expect(division.reload.parent).to eq(company)
      expect(division.kind).to eq('division')
    end
  end

  describe 'POST #create' do
    before { stub_store_preferences(store, company_registration: true) }

    it 'registers a root company with the caller as its Admin' do
      post :create, params: { name: 'Nowak Tools' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['name']).to eq('Nowak Tools')
      expect(json_response['status']).to eq('pending')
      expect(json_response['permissions']).to include('write_company_members', 'write_company_carts')

      founded = store.companies.find_by(name: 'Nowak Tools')
      expect(founded.kind).to eq('company')
      expect(founded.parent_id).to be_nil
      expect(founded.memberships.map(&:customer)).to eq([user])
    end

    it 'answers with a code of its own when the store does not take registrations' do
      stub_store_preferences(store, company_registration: false)

      post :create, params: { name: 'Nowak Tools' }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(json_response['error']).to eq(
        'code' => 'company_registration_disabled', 'message' => 'This store does not accept company registrations'
      )
    end

    it 'stores the free-form registration answers under metadata' do
      post :create, params: { name: 'Nowak Tools', registration: { vat_number: 'PL123', employees: '50' } }, as: :json

      expect(response).to have_http_status(:created)
      expect(store.companies.find_by(name: 'Nowak Tools').metadata['registration']).to eq(
        'vat_number' => 'PL123', 'employees' => '50'
      )
    end

    context 'with custom fields' do
      let!(:industry) do
        create_custom_field_definition(
          resource_type: 'Spree::Company',
          label: 'Industry',
          store: store,
          namespace: 'profile',
          key: 'industry',
          storefront_writable: true,
          validations: { required: true }
        )
      end

      it 'writes them with the company' do
        post :create, params: { name: 'Nowak Tools', custom_fields: [{ key: 'profile.industry', value: 'Construction' }],
                                expand: 'custom_fields' }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['custom_fields']).to contain_exactly(a_hash_including('key' => 'profile.industry', 'value' => 'Construction'))
        founded = store.companies.find_by(name: 'Nowak Tools')
        expect(founded.get_custom_field('profile.industry').value).to eq('Construction')
        expect(founded.event_payload['custom_fields']).to contain_exactly(a_hash_including('key' => 'profile.industry'))
      end

      it 'refuses a registration missing a required field, creating no company' do
        post :create, params: { name: 'Nowak Tools' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details')).to eq('custom_fields.profile.industry' => ["can't be blank"])
        expect(store.companies.where(name: 'Nowak Tools')).to be_empty
      end

      it 'refuses an unknown key, creating no company' do
        custom_fields = [{ key: 'profile.industry', value: 'Construction' }, { key: 'profile.tier', value: 'gold' }]
        post :create, params: { name: 'Nowak Tools', custom_fields: custom_fields }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(store.companies.where(name: 'Nowak Tools')).to be_empty
      end
    end

    it 'refuses a second founding by the same customer' do
      Spree::CompanyMembership.create!(company: company, customer: user)

      post :create, params: { name: 'Second Business' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('already registered')
      expect(store.companies.where(name: 'Second Business')).to be_empty
    end

    # The declared :hash type does not filter the raw params this path reads,
    # so a scalar under the key reaches the workflow, which refuses it.
    it 'refuses registration answers that are not a hash' do
      post :create, params: { name: 'Nowak Tools', registration: 'not-a-hash' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(store.companies.where(name: 'Nowak Tools')).to be_empty
    end

    it 'refuses nested registration answers' do
      post :create, params: { name: 'Nowak Tools', registration: { address: { city: 'Warsaw' } } }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include('Registration answers')
      expect(store.companies.where(name: 'Nowak Tools')).to be_empty
    end

    it 'refuses an invalid registration' do
      post :create, params: { name: '' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it '401s a guest' do
      request.headers['Authorization'] = nil

      post :create, params: { name: 'Nowak Tools' }, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
