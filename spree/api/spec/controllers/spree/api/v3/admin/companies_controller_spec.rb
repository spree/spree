require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CompaniesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) do
    Spree::Company.create!(store: store, name: 'Acme Industrial').tap { |record| record.set_external_id('erp', 'ACME-1') }
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the store companies' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('comp_')
      expect(row['name']).to eq('Acme Industrial')
      expect(row['external_references']).to eq('erp' => 'ACME-1')
      expect(row['kind']).to eq('company')
      expect(row['parent_id']).to be_nil
    end

    it 'hides companies belonging to another store' do
      other = Spree::Company.create!(name: 'Acme Corp 2', store: spree_stores(:other))

      get :index, as: :json

      expect(json_response['data'].map { |row| row['id'] }).not_to include(other.prefixed_id)
    end

    it 'counts children, and members across the whole subtree' do
      division = Spree::Company.create!(name: 'Acme Corp 3', store: store, parent: company, kind: 'division')
      Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company)
      Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: division)

      get :index, as: :json

      row = json_response['data'].find { |r| r['id'] == company.prefixed_id }
      expect(row['children_count']).to eq(1)
      expect(row['members_count']).to eq(2)

      division_row = json_response['data'].find { |r| r['id'] == division.prefixed_id }
      expect(division_row['members_count']).to eq(1)
    end

    it 'says which companies wait for their registrant to confirm an email' do
      stub_store_preferences(require_customer_email_confirmation: true)
      companies = %w[waiting confirmed].map do |name|
        registrant = create_customer(email: "#{name}@example.com", email_confirmed_at: (Time.current if name == 'confirmed'))
        Spree::Company.create!(name: name, store: store, registered_by: registrant).tap do |company|
          Spree::CompanyMembership.create!(company: company, customer: registrant)
        end
      end

      get :index, params: { q: { id_in: companies.map(&:prefixed_id) } }, as: :json

      expect(json_response['data'].to_h { |row| [row['name'], row['awaiting_email_confirmation']] }).
        to eq('waiting' => true, 'confirmed' => false)
    end

    it 'filters roots and children through Ransack' do
      child = Spree::Company.create!(name: 'Acme Corp 4', store: store, parent: company, kind: 'division')

      get :index, params: { q: { parent_id_null: 1 } }, as: :json
      expect(json_response['data'].map { |r| r['id'] }).to contain_exactly(company.prefixed_id)

      get :index, params: { q: { parent_id_eq: company.prefixed_id } }, as: :json
      expect(json_response['data'].map { |r| r['id'] }).to contain_exactly(child.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'expands children on request' do
      child = Spree::Company.create!(store: store, parent: company, kind: 'division', name: 'Berlin Division')

      get :show, params: { id: company.prefixed_id, expand: 'children' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['children'].first['name']).to eq('Berlin Division')
      expect(json_response['children'].first['id']).to eq(child.prefixed_id)
    end

    it 'expands the address book and memberships on request' do
      Spree::Address.create!(
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: company,
        label: 'HQ'
      )
      Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company)

      get :show, params: { id: company.prefixed_id, expand: 'addresses,memberships' }, as: :json

      expect(json_response['addresses'].first['label']).to eq('HQ')
      expect(json_response['memberships'].first['email']).to be_present
    end

    it '404s for another store company' do
      get :show, params: { id: Spree::Company.create!(name: 'Acme Corp 6', store: spree_stores(:other)).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates a root company bound to the current store' do
      post :create, params: { name: 'Globex' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['name']).to eq('Globex')
      expect(json_response['kind']).to eq('company')
      expect(Spree::Company.find_by(name: 'Globex').store).to eq(store)
    end

    it 'creates a division under a parent' do
      post :create, params: { name: 'West Plant', kind: 'division', parent_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['kind']).to eq('division')
      expect(json_response['parent_id']).to eq(company.prefixed_id)
    end

    it '404s a parent belonging to another store' do
      foreign = Spree::Company.create!(name: 'Acme Corp 7', store: spree_stores(:other))

      post :create, params: { name: 'X', parent_id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'rejects a division at the root' do
      post :create, params: { name: 'Rootless', kind: 'division' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'records the external identity the connector sent' do
      post :create, params: { name: 'Globex', external_references: [{ system: 'erp', external_id: 'GLBX' }] }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['external_references']).to eq('erp' => 'GLBX')
      expect(Spree::Company.find_by(name: 'Globex').external_id_for('erp')).to eq('GLBX')
    end

    it 'updates the existing record when the external id is already known' do
      expect do
        post :create, params: { name: 'Acme Renamed', external_references: [{ system: 'erp', external_id: 'ACME-1' }] },
                      as: :json
      end.not_to change(Spree::Company, :count)

      expect(company.reload.name).to eq('Acme Renamed')
    end

    it 'rejects a company with no name' do
      post :create, params: {}, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'the PO requirement flag' do
    it 'defaults to off' do
      get :show, params: { id: company.prefixed_id }

      expect(json_response['po_number_required']).to be(false)
    end

    it 'is switched on through the company form' do
      patch :update, params: { id: company.prefixed_id, po_number_required: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['po_number_required']).to be(true)
      expect(company.reload.po_number_required).to be(true)
    end
  end

  describe 'PATCH #update' do
    it 'renames a company' do
      patch :update, params: { id: company.prefixed_id, name: 'Acme Global' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(company.reload.name).to eq('Acme Global')
    end

    it 'addresses the company by the identity the external system knows' do
      patch :update, params: { id: 'external:erp:ACME-1', name: 'Acme Via ERP' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(company.reload.name).to eq('Acme Via ERP')
    end

    it 'leaves other systems alone when one connector writes its key' do
      company.set_external_id('crm', 'CUST-9')

      patch :update, params: { id: company.prefixed_id,
                               external_references: [{ system: 'erp', external_id: 'ACME-2' }] }, as: :json

      expect(company.reload.external_id_for('erp')).to eq('ACME-2')
      expect(company.external_id_for('crm')).to eq('CUST-9')
    end

    it 'does not reach a company in another store through its external id' do
      other = Spree::Company.create!(name: 'Acme Corp 8', store: spree_stores(:other))
      other.set_external_id('erp', 'OTHER-1')

      patch :update, params: { id: 'external:erp:OTHER-1', name: 'Hijacked' }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(other.reload.name).not_to eq('Hijacked')
    end

    it 're-parents a node, revalidating the tree' do
      other_root = Spree::Company.create!(name: 'Acme Corp 9', store: store)
      child = Spree::Company.create!(name: 'Acme Corp 10', store: store, parent: company, kind: 'division')

      patch :update, params: { id: child.prefixed_id, parent_id: other_root.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(child.reload.parent).to eq(other_root)
    end

    it 'refuses a cycle' do
      child = Spree::Company.create!(name: 'Acme Corp 11', store: store, parent: company)

      patch :update, params: { id: company.prefixed_id, parent_id: child.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'DELETE #destroy' do
    it 'removes the node and its subtree' do
      Spree::Company.create!(name: 'Acme Corp 12', store: store, parent: company, kind: 'division')

      delete :destroy, params: { id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Company.count).to eq(0)
    end
  end

  describe 'status changes' do
    # A staff token alone: the shared headers carry a secret key, which would
    # authorize the request by itself.
    let(:headers) { { 'Authorization' => "Bearer #{admin_jwt_token}" } }

    { approve: %w[pending active], deny: %w[pending denied], suspend: %w[active suspended], close: %w[active closed] }.
      each do |action, (from, to)|
        it "moves a company from #{from} to #{to} with #{action}" do
          company.update!(status: from)

          patch action, params: { id: company.prefixed_id }, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_response['status']).to eq(to)
        end
      end

    it 'explains a refused change' do
      patch :deny, params: { id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq('Only pending companies can be denied')
    end

    it 'finds no company of another store' do
      other = Spree::Company.create!(name: 'Acme Corp 60', store: spree_stores(:other), status: 'pending')

      patch :approve, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(other.reload).to be_pending
    end

    it 'does not take a status through an update' do
      patch :update, params: { id: company.prefixed_id, status: 'suspended' }, as: :json

      expect(company.reload).to be_active
    end

    it 'filters by status' do
      waiting = Spree::Company.create!(name: 'Acme Corp 61', store: store, status: 'pending')

      get :index, params: { q: { status_eq: 'pending' } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([waiting.prefixed_id])
    end
  end
end
