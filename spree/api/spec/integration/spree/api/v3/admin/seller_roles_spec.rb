# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Seller Roles API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let(:'x-spree-api-key') { secret_api_key.plaintext_token }

  path '/api/v3/admin/seller_roles' do
    get 'List seller roles' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns the roles the marketplace defines for its sellers' teams, the
        Owner role first. Every seller's owner holds the Owner role; sellers
        give the others to their teammates. A role's `permissions` come from
        `GET /admin/permissions?audience=seller`.
      DESC
      admin_scope :read, :sellers
      admin_sdk_example 'seller-roles/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'seller roles found' do
        before { Spree::SellerRole.create!(store: store, name: 'Catalog', permissions: %w[write_products]) }

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('name')).to eq(%w[Owner Catalog])
        end
      end
    end

    post 'Create a seller role' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Creates a role sellers can give their teammates. Every seller gets it at
        once. `permissions` may hold only keys a seller role can hold.
      DESC
      admin_scope :write, :sellers
      admin_sdk_example 'seller-roles/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'seller role created' do
        let(:body) { { name: 'Catalog', description: 'Lists products', permissions: %w[write_products write_stock] } }

        run_test! do |response|
          expect(JSON.parse(response.body)).to include('name' => 'Catalog', 'permissions' => %w[write_products write_stock])
        end
      end

      response '422', 'invalid request' do
        let(:body) { { name: 'Staffer', permissions: %w[write_settings] } }

        run_test!
      end
    end
  end

  path '/api/v3/admin/seller_roles/{id}' do
    parameter name: :id, in: :path, type: :string

    patch 'Update a seller role' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Changes a seller role. The change reaches every seller's team at once.
        The Owner role always keeps `write_seller_profile` and
        `write_seller_team`; only it can hold `all_permissions`.
      DESC
      admin_scope :write, :sellers
      admin_sdk_example 'seller-roles/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'seller role updated' do
        let(:id) { Spree::SellerRole.create!(store: store, name: 'Catalog', permissions: %w[write_products]).prefixed_id }
        let(:body) { { permissions: %w[write_products write_media] } }

        run_test!
      end
    end

    delete 'Delete a seller role' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Deletes a seller role. Refused for the Owner role, and while anyone
        holds the role or an invitation to it can still be accepted; the error
        names those sellers.
      DESC
      admin_scope :write, :sellers
      admin_sdk_example 'seller-roles/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'seller role deleted' do
        let(:id) { Spree::SellerRole.create!(store: store, name: 'Obsolete').prefixed_id }

        run_test!
      end

      response '422', 'seller role cannot be deleted' do
        let(:id) { Spree::SellerRole.owner_for(store).prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/seller_roles/{id}/link_sellers' do
    parameter name: :id, in: :path, type: :string

    post 'Link sellers to a seller role' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Links every seller whose role is not linked to this one yet, so later
        edits reach them. For the Owner role these are owners from before 6.2,
        including ones someone narrowed by hand: linking gives those owners
        back what was taken away. List them first with
        `GET /admin/seller_roles/{id}/unlinked_sellers`.
      DESC
      admin_scope :write, :sellers
      admin_sdk_example 'seller-roles/link-sellers'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'sellers linked' do
        let(:id) { Spree::SellerRole.owner_for(store).prefixed_id }

        before do
          seller = Spree::Seller.create!(store: store, name: 'Bright Sparks')
          Spree::Role.create!(resource: seller, name: 'admin', mutable: false, permissions: %w[read_orders])
        end

        run_test! do |response|
          expect(JSON.parse(response.body)['unlinked_sellers_count']).to eq(0)
        end
      end
    end
  end

  path '/api/v3/admin/seller_roles/{seller_role_id}/unlinked_sellers' do
    parameter name: :seller_role_id, in: :path, type: :string

    get 'List sellers not linked to a seller role' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Lists the sellers whose role is not linked to this one, so editing it
        does not reach them, with the permissions linking would give each.
        For the Owner role these are owners from before 6.2.
      DESC
      admin_scope :read, :sellers
      agent_tool true
      admin_sdk_example 'seller-roles/unlinked-sellers'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'unlinked sellers found' do
        let(:seller_role_id) { Spree::SellerRole.owner_for(store).prefixed_id }

        before do
          seller = Spree::Seller.create!(store: store, name: 'Bright Sparks')
          Spree::Role.create!(resource: seller, name: 'admin', mutable: false, permissions: %w[read_orders write_seller_profile])
        end

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('SellerRoleUnlinkedSeller'))

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].sole['gained_permissions']).to include('write_orders')
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/roles' do
    parameter name: :seller_id, in: :path, type: :string

    get "List a seller's roles" do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Lists the roles one seller's team can hold: one for each seller role,
        plus any a developer made for this seller alone. Use these ids for
        `role_id` when inviting to the seller and `role_ids` when changing a
        member's roles.
      DESC
      admin_scope :read, :sellers
      admin_sdk_example 'sellers/roles-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'roles found' do
        let(:seller) { Spree::Seller.create!(store: store, name: 'Bright Sparks') }
        let(:seller_id) { seller.prefixed_id }

        before do
          Spree::SellerRole.create!(store: store, name: 'Catalog', permissions: %w[write_products])
          Spree::Role.default_admin_role(seller)
        end

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('Role'))

        run_test! do |response|
          expect(JSON.parse(response.body)['data'].pluck('name')).to eq(%w[Owner Catalog])
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/team/{id}' do
    parameter name: :seller_id, in: :path, type: :string
    parameter name: :id, in: :path, type: :string

    patch "Change a seller member's roles" do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Replaces the roles a member holds on this seller, and withdraws their
        other pending invitations to it. `role_ids` come from
        `GET /admin/sellers/{seller_id}/roles`; any other id answers 404.
      DESC
      admin_scope :write, :sellers
      admin_sdk_example 'sellers/team-update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      let(:seller) { Spree::Seller.create!(store: store, name: 'Bright Sparks') }
      let(:seller_id) { seller.prefixed_id }
      let(:member) do
        Spree.admin_user_class.create!(email: 'teammate@example.com', password: 'secret123', first_name: 'Tess', last_name: 'Mate')
      end
      let(:id) { member.prefixed_id }
      let!(:catalog) { Spree::SellerRole.create!(store: store, name: 'Catalog', permissions: %w[write_products]) }

      # A second owner, so the member's owner role is not the seller's last.
      before do
        seller.add_user(Spree.admin_user_class.create!(email: 'owner@example.com', password: 'secret123'))
        seller.add_user(member)
      end

      response '200', 'roles changed' do
        let(:body) { { role_ids: [seller.roles.find_by!(seller_role: catalog).prefixed_id] } }

        schema SwaggerSchemaHelpers.ref('SellerTeamMember')

        run_test! do |response|
          expect(JSON.parse(response.body)['roles'].pluck('name')).to eq(['Catalog'])
        end
      end

      response '404', 'role not found' do
        let(:body) { { role_ids: [Spree::Role.default_admin_role(store).prefixed_id] } }

        schema SwaggerSchemaHelpers.error_response

        run_test!
      end
    end
  end
end
