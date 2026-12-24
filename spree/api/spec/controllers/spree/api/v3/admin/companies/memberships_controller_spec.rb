require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Companies::MembershipsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the members with who they are' do
      membership = Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company)

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to eq(membership.prefixed_id)
      expect(row['email']).to eq(membership.customer.email)
      expect(row['company_id']).to eq(company.prefixed_id)
    end

    it 'includes the customer when expanded' do
      customer = Spree.customer_class.create!(
        email: 'customer1@example.com',
        password: 'secret123',
        first_name: 'Ada',
        last_name: 'Lovelace'
      )
      Spree::CompanyMembership.create!(company: company, customer: customer)

      get :index, params: { company_id: company.prefixed_id, expand: 'customer' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].first['customer']).to include(
        'id' => customer.prefixed_id, 'full_name' => 'Ada Lovelace'
      )
    end

    it '404s under another store company' do
      get :index, params: { company_id: Spree::Company.create!(
        name: 'Acme Corp 2',
        store: spree_stores(:other)
      ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    context 'when the email belongs to an existing customer' do
      let!(:customer) do
        Spree.customer_class.create!(
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          email: 'buyer@example.com'
        )
      end

      it 'creates the membership immediately' do
        post :create, params: { company_id: company.prefixed_id, customer_email: 'buyer@example.com' }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cmem_')
        expect(json_response['email']).to eq('buyer@example.com')
        expect(company.memberships.sole.customer).to eq(customer)
      end

      it 'rejects a duplicate membership' do
        Spree::CompanyMembership.create!(company: company, customer: customer)

        post :create, params: { company_id: company.prefixed_id, customer_email: 'buyer@example.com' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'when given an existing customer by id' do
      let!(:customer) { spree_customers(:jane) }

      it 'creates the membership immediately' do
        post :create, params: { company_id: company.prefixed_id, customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cmem_')
        expect(company.memberships.sole.customer).to eq(customer)
      end

      it '404s for an unknown customer' do
        post :create, params: { company_id: company.prefixed_id, customer_id: 'cus_unknown' }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(company.memberships).to be_empty
      end
    end

    context 'when the email is unknown' do
      it 'creates an invitation instead' do
        post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com' }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cinv_')
        expect(json_response['email']).to eq('new@example.com')
        expect(json_response['status']).to eq('pending')
        expect(json_response).not_to have_key('token')
        expect(company.invitations.sole.inviter).to be_nil
      end
    end
  end

  describe 'roles' do
    let!(:customer) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'buyer@example.com'
      )
    end

    it 'creates a Buyer when no role is given' do
      post :create, params: { company_id: company.prefixed_id, customer_email: 'buyer@example.com' }, as: :json

      expect(json_response['role_id']).to eq(company.buyer_role.prefixed_id)
      expect(json_response['role']).to include('name' => 'buyer')
    end

    it 'creates the member or invitation with the role given' do
      post :create, params: { company_id: company.prefixed_id, customer_email: 'buyer@example.com', role_id: company.admin_role.prefixed_id },
                    as: :json
      post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com', role_id: company.admin_role.prefixed_id },
                    as: :json

      expect(company.memberships.sole.role).to eq(company.admin_role)
      expect(company.invitations.sole.role).to eq(company.admin_role)
    end

    it "404s another company's role" do
      post :create, params: { company_id: company.prefixed_id, customer_email: 'buyer@example.com',
                              role_id: Spree::Company.create!(
                                name: 'Acme Corp 3',
                                store: store
                              ).admin_role.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    # Staff are exempt from the storefront's "a manager remains" rule.
    it 'changes the role, even of the last manager' do
      membership = Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)

      patch :update, params: { company_id: company.prefixed_id, id: membership.prefixed_id, role_id: company.buyer_role.prefixed_id },
                     as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['role_id']).to eq(company.buyer_role.prefixed_id)
      expect(membership.reload.role).to eq(company.buyer_role)
    end
  end
end
