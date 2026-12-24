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
      description 'Renames the node. Needs `write_company_profile`. Structure — the parent and the kind — is managed by the merchant, not by buyers.'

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
        let!(:colleague) do
          Spree.customer_class.create!(
            password: 'secret123',
            first_name: 'Jane',
            last_name: 'Doe',
            email: 'colleague@acme.test'
          )
        end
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
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'orders listed' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role) }
        let!(:order) do
          spree_products(:placed_goods).update_columns(name: 'Denim Shirt', slug: 'denim-shirt')
          spree_fulfillments(:placed).update_columns(number: 'R123456789-F1')
          spree_orders(:placed).tap { |o| o.update_columns(company_id: company.id, number: 'R123456789', email: 'jane@example.com') }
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

  path '/api/v3/store/company_invitations/{token}' do
    parameter name: :token, in: :path, type: :string, required: true, description: 'Plaintext invitation token from the invite email'

    get 'Look up an invitation' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Shows what is being joined, so the acceptance page can render before the invitee
        has an account. Deliberately unauthenticated — the token from the email is the
        credential. Spent, revoked and expired tokens are not found.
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

      response '404', 'token spent, revoked or expired' do
        let(:token) { 'no-such-token' }
        let(:'x-spree-api-key') { api_key.token }

        run_test!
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
        Turns the invitation into a membership. Send a registration payload to create the
        account — it is always created with the invited email — or call it authenticated as
        the customer who owns that email to bind the invitation to the existing account.
      DESC

      sdk_example 'company-invitations/accept'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      request_body_for

      response '201', 'membership created' do
        let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@acme.test') }
        let(:token) { invitation.token }
        let(:body) do
          { first_name: 'Ada', password: 'a-strong-password', password_confirmation: 'a-strong-password' }
        end
        let(:'x-spree-api-key') { api_key.token }

        schema '$ref' => '#/components/schemas/CompanyMembership'

        run_test! do |response|
          expect(JSON.parse(response.body)['email']).to eq('new@acme.test')
        end
      end
    end
  end
end
