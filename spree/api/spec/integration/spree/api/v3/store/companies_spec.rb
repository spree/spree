# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Company Self-Service API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial') }

  path '/api/v3/store/account/companies' do
    get 'List my company memberships' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns the authenticated customer's company memberships, each with the node it
        is held on and the path of nodes above it. Standing covers the node and every
        node below it, so a membership on a parent authorizes buying for its divisions.
      DESC

      sdk_example 'account-companies/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'memberships listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('CompanyMembership'))

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].first['company']['name']).to eq('Acme Industrial')
        end
      end

      response '401', 'not authenticated' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { nil }

        run_test!
      end
    end
  end

  path '/api/v3/store/companies' do
    get 'List my companies' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Every company node the customer may act for: the nodes of their memberships and every
        node below them. Each carries `permissions`, the customer's company permission keys on
        it, inherited ones included, so a storefront can show only what the customer may do.
        Filter by `parent_id` to walk the tree one level at a time.
      DESC

      sdk_example 'companies/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'companies listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
        let!(:division) { Spree::Company.create!(kind: 'division', store: store, parent: company, name: 'Berlin') }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.paginated('Company')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.pluck('name')).to contain_exactly('Acme Industrial', 'Berlin')
          expect(data.first['permissions']).to include('write_company_carts')
        end
      end

      response '401', 'not authenticated' do
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { nil }

        run_test!
      end
    end

    post 'Register a company' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Registers a company and makes the signed-in customer its first member, with
        the Admin role. Send values for the company fields the store defined in
        `custom_fields`, and any other answers from your registration form in
        `registration`; both are stored on the company. The new
        company is `pending` until staff approve it, or `active` and may order right away
        when the store turned `auto_approve_companies` on. A customer who hasn't confirmed their email
        address has to do that first: Spree emails them a link, and until they use it the
        company has no prices or orders and can't invite members. A customer can register one
        company per store. Rate-limited like customer registration.

        Refused with `company_registration_disabled` unless the store turned on its
        `company_registration` setting, which `GET /store` returns.
      DESC

      sdk_example 'companies/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      before { stub_store_preferences(store, company_registration: true) }

      response '201', 'company registered' do
        let(:body) { { name: 'Nowak Tools sp. z o.o.', registration: { vat_number: 'PL1234567890' } } }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.ref('Company')

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('Nowak Tools sp. z o.o.')
        end
      end

      response '403', 'the store does not take company registrations' do
        let(:body) { { name: 'Nowak Tools sp. z o.o.' } }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        before { stub_store_preferences(store, company_registration: false) }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['code']).to eq('company_registration_disabled')
        end
      end

      response '422', 'already registered' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
        let(:body) { { name: 'Second Business' } }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        run_test!
      end

      response '401', 'not authenticated' do
        let(:body) { { name: 'Nowak Tools sp. z o.o.' } }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { nil }

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{id}' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'

    get 'Get a company node' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns one node of the buyer's organization, with `permissions`: the buyer's company
        permission keys on it. Requires standing — a membership on the node or on one of its
        ancestors; any other node is not found rather than refused, so its existence is not
        disclosed. Reading needs `read_company_profile`.
      DESC

      sdk_example 'companies/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '200', 'company found' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('Acme Industrial')
        end
      end

      response '404', 'no standing over this node' do
        let(:id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test!
      end
    end

    patch 'Update a company node' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Renames the node or changes the custom fields the store lets customers fill in. Needs
        `write_company_profile`. Structure — the parent and the kind — is managed by the
        merchant, not by buyers.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '200', 'company updated' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:id) { company.prefixed_id }
        let(:body) { { name: 'Acme Industrial Group' } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test! do |response|
          expect(JSON.parse(response.body)['name']).to eq('Acme Industrial Group')
        end
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/members' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'

    get 'List company members' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'The members of this node, each with their company role. Needs `read_company_members`.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'members listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:company_id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].first['email']).to eq(user.email)
        end
      end

      response '403', 'the role cannot read members' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
        let(:company_id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        run_test!
      end
    end

    post 'Add a member by email' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Invites a person to the node by email (a `cinv_...` id) and sends the invite email.
        This is an invitation even when the email already belongs to a customer: they join
        by accepting the emailed token, which proves they own the address and agree to join.
        The response is the same either way, so it does not reveal whether the email has an
        account. Pass `role_id` to choose the role the member gets; without it they are a
        Buyer. Needs `write_company_members`, and every key of the role given.
      DESC

      sdk_example 'companies/members-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '201', 'invitation sent' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:colleague) { create_customer(email: 'colleague@acme.test') }
        let(:company_id) { company.prefixed_id }
        let(:body) { { customer_email: 'colleague@acme.test' } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema '$ref' => '#/components/schemas/CompanyInvitation'

        run_test! do |response|
          expect(JSON.parse(response.body)['email']).to eq('colleague@acme.test')
        end
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/members/{id}' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Membership ID (cmem_...)'

    patch 'Change a member role' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Gives a member another of the company's roles. Needs `write_company_members` and every
        key both the member's current role and the new one hold. Refused when it would leave
        nobody who can manage the company's members.
      DESC

      sdk_example 'companies/members-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '200', 'role changed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:colleague) { Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company) }
        let(:company_id) { company.prefixed_id }
        let(:id) { colleague.prefixed_id }
        let(:body) { { role_id: company.admin_role.prefixed_id } }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        schema '$ref' => '#/components/schemas/CompanyMembership'

        run_test! do |response|
          expect(JSON.parse(response.body)['role']['name']).to eq('admin')
        end
      end

      response '422', 'the last member who can manage members' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:company_id) { company.prefixed_id }
        let(:id) { membership.prefixed_id }
        let(:body) { { role_id: company.buyer_role.prefixed_id } }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        run_test!
      end
    end

    delete 'Remove a member' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Removes a member, or lets the caller leave. Removing someone else needs
        `write_company_members` and every key their role holds. Refused when it would leave
        nobody who can manage the company's members. The customer account is untouched.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '204', 'member removed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:colleague) { Spree::CompanyMembership.create!(customer: spree_customers(:sam), company: company) }
        let(:company_id) { company.prefixed_id }
        let(:id) { colleague.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/roles' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'

    get 'List the roles I can give' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The node's member roles the caller may give: those holding no key the caller lacks.
        Needs `write_company_members`. Roles are read only through the Store API.
      DESC

      sdk_example 'companies/roles-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'roles listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:company_id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.paginated('CompanyRole')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('name')).to contain_exactly('admin', 'buyer')
        end
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/invitations' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'

    get 'List pending company invitations' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'The invitations to this node that nobody has accepted or revoked yet, each with the role it gives. Needs `read_company_members`.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'invitations listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'colleague@acme.test') }
        let(:company_id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema SwaggerSchemaHelpers.paginated('CompanyInvitation')

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |row| row['id'] }).to eq([invitation.prefixed_id])
        end
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/addresses' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'

    get 'List the company address book' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'The labeled ship-to and bill-to sites this node owns. A node with no default of its own falls back to its nearest ancestor when prefilling checkout.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'addresses listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:entry) do
          Spree::Address.create!(
            address1: '10 Lovely Street',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            owner: company,
            label: 'Headquarters'
          )
        end
        let(:company_id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].first['label']).to eq('Headquarters')
        end
      end
    end

    post 'Add an address book entry' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Adds a labeled site to the node. Pass `default_billing: true` or `default_shipping: true` to make it the default of that kind.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '201', 'address book entry created' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let(:existing) do
          Spree::Address.create!(
            address1: '10 Lovely Street',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            owner: company,
            label: 'Headquarters'
          )
        end
        let(:company_id) { company.prefixed_id }
        let(:body) do
          {
            label: 'Northern Warehouse', first_name: 'Ada', last_name: 'Lovelace',
            address1: '350 Fifth Avenue', city: 'New York', postal_code: '10118',
            country_code: existing.country.iso, state_code: existing.state.abbr, phone: '+12125551234',
            default_shipping: true
          }
        end
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema '$ref' => '#/components/schemas/Address'

        run_test! do |response|
          expect(JSON.parse(response.body)['label']).to eq('Northern Warehouse')
        end
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/addresses/{id}' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Address ID (addr_...)'

    patch 'Update an address book entry' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Renames a site or moves the default ship-to or bill-to flag to it. Only one entry per node holds each default.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '200', 'address book entry updated' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:entry) do
          Spree::Address.create!(
            address1: '10 Lovely Street',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            owner: company,
            label: 'Headquarters'
          )
        end
        let(:company_id) { company.prefixed_id }
        let(:id) { entry.prefixed_id }
        let(:body) { { label: 'Northern Warehouse', default_shipping: true } }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema '$ref' => '#/components/schemas/Address'

        run_test! do |response|
          expect(JSON.parse(response.body)['label']).to eq('Northern Warehouse')
        end
      end
    end

    delete 'Remove an address book entry' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Takes the site out of the address book. Orders already placed to it keep their own copy of the address.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '204', 'address book entry removed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:entry) do
          Spree::Address.create!(
            address1: '10 Lovely Street',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            owner: company,
            label: 'Headquarters'
          )
        end
        let(:company_id) { company.prefixed_id }
        let(:id) { entry.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/tax_identifiers' do
    parameter name: :company_id, in: :path, type: :string, required: true

    get 'List company tax numbers' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The company's tax numbers, one per kind. A division answers with those of the company
        it belongs to: the nearest node of kind `company` in its `ancestors`. A company never
        answers with the numbers of a company above it. Needs the `read_company_profile`
        permission on the node.
      DESC

      sdk_example 'companies/tax-identifiers-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '200', 'tax numbers listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:tax_identifier) { company.tax_identifiers.create!(kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0)) }
        let(:'x-spree-api-key') { api_key.token }
        let(:Authorization) { "Bearer #{jwt_token}" }
        let(:company_id) { company.prefixed_id }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('TaxIdentifier'))

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/tax_identifier' do
    parameter name: :company_id, in: :path, type: :string, required: true

    let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
    let(:'x-spree-api-key') { api_key.token }
    let(:Authorization) { "Bearer #{jwt_token}" }
    let(:company_id) { company.prefixed_id }

    get 'Get a company tax number' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'The tax number of one kind. A division answers with that of the company it belongs to.'

      sdk_example 'companies/tax-identifiers-get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :kind, in: :query, type: :string, required: true, description: 'The kind of number, such as `eu_vat`.'

      response '200', 'tax number found' do
        let!(:tax_identifier) { company.tax_identifiers.create!(kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0)) }
        let(:kind) { 'eu_vat' }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test!
      end
    end

    put 'Set a company tax number' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Adds the company's number of a kind, or replaces it. Needs the `write_company_profile`
        permission on the node. A changed number loses its verification until it is checked again,
        and staff see that a member changed it. Returns 201 when the company had no number of
        this kind, 200 when it replaced one.

        Open carts of the company are taxed with the new number no later than when payment is
        asked for. A cart whose payment was already taken keeps the number it was paid with.

        A company may set its numbers while it waits for approval or is suspended. Refused with
        `company_not_legal_entity` for a division, and with `company_closed` for a denied or
        closed company.
      DESC

      sdk_example 'companies/tax-identifiers-set'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '201', 'tax number set' do
        let(:body) { { kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0) } }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test! { expect(company.tax_identifiers.sole.value).to eq(TaxIdentifierValidatorHelpers.eu_vat_number(0)) }
      end

      response '200', 'tax number replaced' do
        let!(:tax_identifier) { company.tax_identifiers.create!(kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(1)) }
        let(:body) { { kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0) } }

        schema '$ref' => '#/components/schemas/TaxIdentifier'

        run_test! { expect(tax_identifier.reload.value).to eq(TaxIdentifierValidatorHelpers.eu_vat_number(0)) }
      end

      response '422', 'malformed number, or a node that holds none' do
        let(:body) { { kind: 'eu_vat', value: 'nonsense' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Remove a company tax number' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Removes the company's number of one kind. Placed orders keep the number they were taxed
        with. Refused in the same cases as setting one.
      DESC

      sdk_example 'companies/tax-identifiers-delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      parameter name: :kind, in: :query, type: :string, required: true, description: 'The kind of number, such as `eu_vat`.'

      response '204', 'tax number removed' do
        let!(:tax_identifier) { company.tax_identifiers.create!(kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(0)) }
        let(:kind) { 'eu_vat' }

        run_test! { expect(company.tax_identifiers.reload).to be_empty }
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/invitations/{id}' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Invitation ID (cinv_...)'

    delete 'Revoke an invitation' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Withdraws a pending invitation, spending its token. Needs `write_company_members`.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '204', 'invitation revoked' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'pending@acme.test') }
        let(:company_id) { company.prefixed_id }
        let(:id) { invitation.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/orders' do
    parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'

    get 'List the company purchases' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Completed orders placed for this node and every node below it, so a parent sees what its
        divisions bought. Without `read_company_orders` the list holds only the caller's own orders.
        `buyer` says who placed each one.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'orders listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:order) do
          spree_products(:placed_goods).update_columns(name: 'Denim Shirt', slug: 'denim-shirt')
          spree_fulfillments(:placed).update_columns(number: 'R123456789-F1')
          buyer = create_customer(email: 'jane.buyer@example.com', first_name: 'Jane', last_name: 'Doe')
          spree_orders(:placed).tap do |o|
            o.update_columns(company_id: company.id, number: 'R123456789', email: buyer.email, customer_id: buyer.id)
          end
        end
        let(:company_id) { company.prefixed_id }
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].map { |o| o['id'] }).to include(order.prefixed_id)
        end
      end
    end
  end

  describe 'reading one company order' do
    let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
    let(:colleague) { create_customer(email: 'jane.buyer@example.com', first_name: 'Jane', last_name: 'Doe') }
    let(:order) do
      spree_products(:placed_goods).update_columns(name: 'Denim Shirt', slug: 'denim-shirt')
      spree_fulfillments(:placed).update_columns(number: 'R123456789-F1')
      spree_orders(:placed).tap do |order|
        order.update_columns(company_id: company.id, number: 'R123456789', email: colleague.email, customer_id: colleague.id)
      end
    end
    let(:company_id) { company.prefixed_id }
    let(:order_id) { order.prefixed_id }
    let(:'x-spree-api-key') { api_key.token }
    let(:Authorization) { "Bearer #{jwt_token}" }

    def pdf(filename)
      { io: StringIO.new("%PDF-1.4\n%file\n%%EOF\n"), filename: filename, content_type: 'application/pdf' }
    end

    path '/api/v3/store/companies/{company_id}/orders/{id}' do
      parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
      parameter name: :id, in: :path, type: :string, required: true,
                description: 'Prefixed ID of the order, of the cart it was placed from, or of its order group'

      get 'Get a company purchase' do
        tags 'Companies'
        produces 'application/json'
        security [api_key: [], bearer_auth: []]
        description <<~DESC
          One completed order placed for this node or a node below it. Without `read_company_orders` only the
          caller's own orders are found; anyone else's is a 404. Read only: returns, claims, uploads and invoice
          requests stay with the customer who placed the order.

          Takes the same ids as `GET /orders/{id}`. The company's list holds one order per seller; the id of a
          checkout that reached several sellers, or of its cart, answers with the **order group** instead, with
          those orders inside it.

          `buyer` says who placed it. Gift card codes are masked and download links left
          out: they belong to the buyer.
        DESC
        sdk_example 'companies/orders-get'

        parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
        parameter name: 'Authorization', in: :header, type: :string, required: true
        parameter name: :expand, in: :query, type: :string, required: false,
                  description: 'Comma-separated associations to expand, such as `custom_fields`.'
        parameter name: :fields, in: :query, type: :string, required: false,
                  description: 'Comma-separated list of fields to include (e.g., number,total). id is always included.'

        response '200', 'order group found', document: false do
          let(:id) do
            Spree::OrderGroup.create!(
              store: store, cart: Spree::Cart.create!(store: store, customer: colleague, currency: 'USD'),
              customer: colleague, currency: 'USD', email: colleague.email
            ).tap { |group| order.update_columns(order_group_id: group.id) }.prefixed_id
          end

          schema oneOf: [{ '$ref' => '#/components/schemas/Order' }, { '$ref' => '#/components/schemas/OrderGroup' }]

          run_test! do |response|
            expect(JSON.parse(response.body)['orders'].pluck('id')).to eq([order.prefixed_id])
          end
        end

        response '200', 'order found' do
          let(:id) { order_id }

          schema oneOf: [{ '$ref' => '#/components/schemas/Order' }, { '$ref' => '#/components/schemas/OrderGroup' }]

          run_test! do |response|
            expect(JSON.parse(response.body)).to include('buyer' => { 'id' => colleague.prefixed_id, 'full_name' => 'Jane Doe' })
          end
        end

        response '404', 'order not placed for the company' do
          let(:id) { spree_orders(:other_placed).prefixed_id }

          schema '$ref' => '#/components/schemas/ErrorResponse'

          run_test!
        end
      end
    end

    path '/api/v3/store/companies/{company_id}/orders/{order_id}/invoices' do
      parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
      parameter name: :order_id, in: :path, type: :string, required: true

      get "List a company purchase's invoices" do
        tags 'Companies'
        produces 'application/json'
        security [api_key: [], bearer_auth: []]
        description <<~DESC
          The invoices, receipts and credit notes on one of the company's orders, whoever placed it. Needs
          `read_company_orders` for a colleague's order.
        DESC
        sdk_example 'companies/orders-invoices-list'

        parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
        parameter name: 'Authorization', in: :header, type: :string, required: true
        pagination_parameters
        filter_parameters_for

        response '200', 'invoices listed' do
          let!(:invoice) { create_invoice }

          run_test! do |response|
            expect(JSON.parse(response.body)['data'].pluck('id')).to eq([invoice.prefixed_id])
          end
        end
      end
    end

    path '/api/v3/store/companies/{company_id}/orders/{order_id}/invoices/{id}/download' do
      parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
      parameter name: :order_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      get "Download a company purchase's invoice" do
        tags 'Companies'
        produces 'application/pdf'
        security [api_key: [], bearer_auth: []]
        description 'Streams the PDF to whoever may read the order through the company.'

        parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
        parameter name: 'Authorization', in: :header, type: :string, required: true

        response '200', 'the PDF' do
          let(:id) { create_invoice.prefixed_id }

          schema type: :string, format: :binary

          run_test! { |response| expect(response.body).to start_with('%PDF') }
        end
      end
    end

    path '/api/v3/store/companies/{company_id}/orders/{order_id}/documents' do
      parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
      parameter name: :order_id, in: :path, type: :string, required: true

      get "List a company purchase's documents" do
        tags 'Companies'
        produces 'application/json'
        security [api_key: [], bearer_auth: []]
        description <<~DESC
          The documents the merchant made visible on one of the company's orders. What the buyer uploaded
          themselves is listed only for the buyer. Needs `read_company_orders` for a colleague's order.
        DESC
        sdk_example 'companies/orders-documents-list'

        parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
        parameter name: 'Authorization', in: :header, type: :string, required: true
        pagination_parameters
        filter_parameters_for

        response '200', 'documents listed' do
          let!(:document) { create_document }

          run_test! do |response|
            expect(JSON.parse(response.body)['data'].pluck('id')).to eq([document.prefixed_id])
          end
        end
      end
    end

    path '/api/v3/store/companies/{company_id}/orders/{order_id}/documents/{id}/download' do
      parameter name: :company_id, in: :path, type: :string, required: true, description: 'Company node ID (comp_...)'
      parameter name: :order_id, in: :path, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      get "Download a company purchase's document" do
        tags 'Companies'
        produces 'application/octet-stream'
        security [api_key: [], bearer_auth: []]
        description 'Streams the file to whoever may list it.'

        parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
        parameter name: 'Authorization', in: :header, type: :string, required: true

        response '200', 'the file' do
          let(:id) { create_document.prefixed_id }

          schema type: :string, format: :binary

          run_test! { |response| expect(response.body).to start_with('%PDF') }
        end
      end
    end

    def create_invoice
      issuer = Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH')
      Spree::Invoice.create!(
        order: order, store: store, issuer: issuer, kind: 'invoice', source: 'uploaded', number: 'INV-2026-0001',
        issued_on: Date.current, currency: 'USD', total: 100, net_total: BigDecimal('81.30'),
        tax_total: BigDecimal('18.70'), file: pdf('INV-2026-0001.pdf')
      )
    end

    def create_document
      Spree::OrderDocument.create!(order: order, store: store, label: 'Specification', customer_visible: true, file: pdf('specification.pdf'))
    end
  end

  path '/api/v3/store/company_invitations/{token}' do
    parameter name: :token, in: :path, type: :string, required: true, description: 'Plaintext invitation token from the invite email'

    get 'Look up an invitation' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Shows what is being joined, so the acceptance page can render before the invitee
        has an account. Deliberately unauthenticated — the token from the email is the
        credential. A token that no longer works answers 404 with a code that says why:
        `company_invitation_accepted`, `company_invitation_revoked` or
        `company_invitation_expired`. Nothing else about the invitation is returned. An
        unknown token answers `record_not_found`.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :expand, in: :query, type: :string, required: false,
                description: 'Send `company` to include the company the invitation is to.'

      response '200', 'invitation found' do
        let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@acme.test') }
        let(:token) { invitation.token }
        let(:'x-spree-api-key') { api_key.token }
        let(:expand) { 'company' }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['company']['name']).to eq('Acme Industrial')
          expect(data['company_name']).to eq('Acme Industrial')
          expect(data).not_to have_key('token')
        end
      end

      response '404', 'token unknown, or its invitation accepted, revoked or expired' do
        let!(:invitation) do
          Spree::CompanyInvitation.create!(company: company, email: 'new@acme.test', expires_at: 1.day.ago)
        end
        let(:token) { invitation.token }
        let(:'x-spree-api-key') { api_key.token }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['code']).to eq('company_invitation_expired')
        end
      end
    end
  end

  path '/api/v3/store/company_invitations/{token}/accept' do
    parameter name: :token, in: :path, type: :string, required: true, description: 'Plaintext invitation token from the invite email'

    post 'Accept an invitation' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Turns the invitation into a membership. There are two ways to call it:

        - **Someone new** sends what `POST /customers` takes, without the email: the account
          is always created with the invited one. The account and the membership are created
          together or not at all, and the response adds `token`, `refresh_token` and `user`
          to the membership, so the person is signed in.
        - **Someone with an account** calls it signed in as the customer who owns that email.
          They keep the session they have, so the response is the membership alone. Without
          signing in, the request is refused with an error on `email`.

        A token that no longer works answers 404 with the same codes as the lookup.
      DESC

      sdk_example 'company-invitations/accept'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      request_body_for

      response '201', 'membership created' do
        let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@acme.test') }
        let(:token) { invitation.token }
        let(:body) do
          {
            first_name: 'Ada', password: 'a-strong-password', password_confirmation: 'a-strong-password',
            accepts_email_marketing: true, terms_of_service: true
          }
        end
        let(:'x-spree-api-key') { api_key.token }

        schema '$ref' => '#/components/schemas/AcceptedCompanyInvitation'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['email']).to eq('new@acme.test')
          expect(data['user']['email']).to eq('new@acme.test')
        end
      end

      response '404', 'token unknown, or its invitation accepted, revoked or expired' do
        let!(:invitation) do
          Spree::CompanyInvitation.create!(company: company, email: 'new@acme.test', accepted_at: 1.day.ago)
        end
        let(:token) { invitation.token }
        let(:body) { { password: 'a-strong-password' } }
        let(:'x-spree-api-key') { api_key.token }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['code']).to eq('company_invitation_accepted')
        end
      end

      response '422', 'the invited email already has an account, or a field is refused' do
        let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: user.email) }
        let(:token) { invitation.token }
        let(:body) { { password: 'a-strong-password' } }
        let(:'x-spree-api-key') { api_key.token }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['details']).to have_key('email')
        end
      end
    end
  end
end
