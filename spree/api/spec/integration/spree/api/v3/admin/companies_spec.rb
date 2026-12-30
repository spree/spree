# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Companies API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  let!(:company) do
    Spree::Company.create!(store: store, name: 'Acme Industrial').tap { |record| record.set_external_id('erp', 'ACME-1') }
  end

  path '/api/v3/admin/companies' do
    get 'List companies' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the business customers of the current store.'
      admin_scope :read, :customers

      admin_sdk_example 'companies/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'companies found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('id')).to include(company.prefixed_id)
        end
      end
    end

    post 'Create a company' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Creates a company node. A root node is a legal entity; pass parent_id and kind to build the organization tree. Exemption certificates and tax registrations hang off legal-entity nodes.'
      admin_scope :write, :customers

      admin_sdk_example 'companies/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      let(:'x-spree-api-key') { secret_api_key.plaintext_token }

      response '201', 'company created' do
        let(:body) do
          { name: 'Globex Corporation', external_references: [{ system: 'erp', external_id: 'GLBX-42' }] }
        end

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('Globex Corporation')
        end
      end

      response '422', 'invalid request' do
        let(:body) { { external_references: [{ system: 'erp', external_id: 'NO-NAME' }] } }

        run_test!
      end
    end
  end

  path '/api/v3/admin/companies/{id}' do
    parameter name: :id, in: :path, type: :string, required: true

    patch 'Update a company' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates a company node. Only the attributes sent change.'
      admin_scope :write, :customers

      admin_sdk_example 'companies/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'company updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { company.prefixed_id }
        let(:body) { { name: 'Acme Industrial Group', po_number_required: true } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Acme Industrial Group')
          expect(data['po_number_required']).to be(true)
        end
      end
    end
  end

  path '/api/v3/admin/companies/{id}/approve' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Company prefixed ID'

    patch 'Approve a company' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Lets a company trade: its members see its prices and can order for it. Approves a `pending` company, and brings back one that was `denied`, `suspended` or `closed`.
      DESC
      admin_scope :write, :customers

      admin_sdk_example 'companies/approve'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      let(:'x-spree-api-key') { secret_api_key.plaintext_token }
      let(:id) { company.prefixed_id }

      response '200', 'company approved' do
        before { company.update!(status: 'pending') }

        schema '$ref' => '#/components/schemas/Company'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('active')
        end
      end

      response '422', "the company's status does not allow it" do
        before { company.update!(status: 'active') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/companies/{id}/deny' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Company prefixed ID'

    patch 'Deny a company' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Turns down a `pending` company. Its members keep their account but get no company prices and can't order for it. Approving it later reverses this.
      DESC
      admin_scope :write, :customers

      admin_sdk_example 'companies/deny'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      let(:'x-spree-api-key') { secret_api_key.plaintext_token }
      let(:id) { company.prefixed_id }

      response '200', 'company denied' do
        before { company.update!(status: 'pending') }

        schema '$ref' => '#/components/schemas/Company'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('denied')
        end
      end

      response '422', "the company's status does not allow it" do
        before { company.update!(status: 'active') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/companies/{id}/suspend' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Company prefixed ID'

    patch 'Suspend a company' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Stops an `active` company, and every company below it, from seeing prices and ordering. Placed orders stay as they are. Approving it reverses this.
      DESC
      admin_scope :write, :customers

      admin_sdk_example 'companies/suspend'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      let(:'x-spree-api-key') { secret_api_key.plaintext_token }
      let(:id) { company.prefixed_id }

      response '200', 'company suspended' do
        before { company.update!(status: 'active') }

        schema '$ref' => '#/components/schemas/Company'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('suspended')
        end
      end

      response '422', "the company's status does not allow it" do
        before { company.update!(status: 'pending') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/companies/{id}/close' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Company prefixed ID'

    patch 'Close a company' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Ends business with an `active` or `suspended` company and keeps its record and orders. It stops trading as a suspended one does. Approving it reverses this.
      DESC
      admin_scope :write, :customers

      admin_sdk_example 'companies/close'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      let(:'x-spree-api-key') { secret_api_key.plaintext_token }
      let(:id) { company.prefixed_id }

      response '200', 'company closed' do
        before { company.update!(status: 'active') }

        schema '$ref' => '#/components/schemas/Company'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('closed')
        end
      end

      response '422', "the company's status does not allow it" do
        before { company.update!(status: 'pending') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
