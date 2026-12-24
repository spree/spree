# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Company Memberships API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  path '/api/v3/admin/companies/{company_id}/memberships' do
    let(:company_id) { company.prefixed_id }
    let(:'x-spree-api-key') { secret_api_key.plaintext_token }

    parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
    parameter name: :Authorization, in: :header, type: :string, required: true
    parameter name: :company_id, in: :path, type: :string, required: true

    get 'List company members' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the people with standing over this node. Standing covers the node and everything below it in the tree.'
      admin_scope :read, :customers

      admin_sdk_example 'companies/memberships/list'

      filter_parameters_for

      response '200', 'members found' do
        let!(:membership) { Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company) }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('id')).to include(membership.prefixed_id)
        end
      end
    end

    post 'Add a member' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds a person to the node, either an existing customer by `customer_id` or anyone by
        `customer_email`. A customer, or an email matching one, becomes a membership immediately
        (a `cmem_…` id); an unknown email becomes an invitation (a `cinv_…` id) and the invite
        email goes out. Pass `role_id` to choose the company role; without it the member is a Buyer.
      DESC
      admin_scope :write, :customers

      admin_sdk_example 'companies/memberships/create'

      request_body_for

      # Listed first: the last 201 example is the one the reference documents.
      response '201', 'existing customer added by id' do
        let!(:customer) do
          Spree.customer_class.create!(
            password: 'secret123',
            first_name: 'Jane',
            last_name: 'Doe',
            email: 'picked@example.com'
          )
        end
        let(:body) { { customer_id: customer.prefixed_id } }

        run_test! do |response|
          expect(JSON.parse(response.body)['email']).to eq('picked@example.com')
        end
      end

      response '201', 'member added' do
        let!(:customer) do
          Spree.customer_class.create!(
            password: 'secret123',
            first_name: 'Jane',
            last_name: 'Doe',
            email: 'buyer@example.com'
          )
        end
        let(:body) { { customer_email: 'buyer@example.com' } }

        run_test! do |response|
          expect(JSON.parse(response.body)['email']).to eq('buyer@example.com')
        end
      end
    end
  end

  path '/api/v3/admin/companies/{company_id}/memberships/{id}' do
    let(:company_id) { company.prefixed_id }
    let(:'x-spree-api-key') { secret_api_key.plaintext_token }

    parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
    parameter name: :Authorization, in: :header, type: :string, required: true
    parameter name: :company_id, in: :path, type: :string, required: true
    parameter name: :id, in: :path, type: :string, required: true

    patch 'Change a member role' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Gives a member another of the company's roles. Staff may take the role that manages
        members from its last holder; the storefront refuses that.
      DESC
      admin_scope :write, :customers

      admin_sdk_example 'companies/memberships/update'

      request_body_for

      response '200', 'role changed' do
        let(:membership) { Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company) }
        let(:id) { membership.prefixed_id }
        let(:body) { { role_id: company.admin_role.prefixed_id } }

        run_test! do |response|
          expect(JSON.parse(response.body)['role_id']).to eq(company.admin_role.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/admin/companies/{company_id}/roles' do
    let(:company_id) { company.prefixed_id }
    let(:'x-spree-api-key') { secret_api_key.plaintext_token }

    parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
    parameter name: :Authorization, in: :header, type: :string, required: true
    parameter name: :company_id, in: :path, type: :string, required: true

    get 'List company roles' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The node's member roles, read only: every company is seeded with `admin` and `buyer`.
        Use a role's id as `role_id` when adding a member or changing their role.
      DESC
      admin_scope :read, :customers

      admin_sdk_example 'companies/roles/list'

      filter_parameters_for

      response '200', 'roles found' do
        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('name')).to contain_exactly('admin', 'buyer')
        end
      end
    end
  end
end
