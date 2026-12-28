# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Sellers API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }
  let!(:seller) do
    Spree::Seller.create!(store: store, name: 'Sparks Audio', contact_email: 'hello@sparks.example')
  end

  def create_transfer
    order = spree_orders(:placed).tap { |order| order.update!(seller: seller) }
    create_seller_transfer(seller: seller, store: store, order: order, amount: 40, status: 'completed')
  end

  path '/api/v3/admin/sellers' do
    get 'List sellers' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns the sellers on this marketplace. `status` says where each one
        is in its life on the marketplace, and `sellable` answers the question
        the status alone cannot: an approved seller who is away cannot be
        bought from either.
      DESC
      admin_scope :read, :sellers

      admin_sdk_example 'sellers/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true,
                description: 'Bearer token for admin authentication'
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Number of records per page'
      filter_parameters_for
      parameter name: :sort, in: :query, type: :string, required: false,
                description: 'Sort by field. Prefix with `-` for descending (e.g., `-created_at`).'

      response '200', 'sellers found' do
        before { Spree::Seller.where.not(id: seller.id).delete_all }

        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema SwaggerSchemaHelpers.paginated('Seller')

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].pluck('id')).to include(seller.prefixed_id)
        end
      end

      response '401', 'unauthorized' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:Authorization) { 'Bearer invalid' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    post 'Create a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Opens a seller record. The seller starts as `pending` and has no team
        yet — invite someone to run it with the `invite` action below.

        `status` is deliberately not writable here or on update: every move
        through the lifecycle is its own action, because each one does more
        than set a column.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'seller created' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: 'Northwind Books', contact_email: 'hi@northwind.example' } }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['name']).to eq('Northwind Books')
          expect(data['status']).to eq('pending')
          expect(data['slug']).to eq('northwind-books')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{id}' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    get 'Get a seller' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns a single seller, including its settlement and tax configuration.'
      admin_scope :read, :sellers

      admin_sdk_example 'sellers/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'seller found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(seller.prefixed_id)
          expect(data['contact_email']).to eq('hello@sparks.example')
        end
      end

      response '404', 'seller not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'sel_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Updates the seller's profile and the settlement configuration the
        operator owns. A `status` sent here is ignored — use the lifecycle
        actions.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'seller updated' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { billing_email: 'billing@sparks.example', payouts_schedule_interval: 'weekly' } }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['billing_email']).to eq('billing@sparks.example')
          expect(data['payouts_schedule_interval']).to eq('weekly')
        end
      end

      response '200', 'seller address written inline' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) do
          {
            billing_address: {
              company: 'Sparks Trading Ltd', address1: '1 Seller Way',
              city: 'London', postal_code: 'EC1A 1BB', country_code: 'GB', phone: '555'
            }
          }
        end

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['billing_address']['address1']).to eq('1 Seller Way')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { name: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    delete 'Delete a seller' do
      tags 'Sellers'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Soft-deletes the seller. Their products are kept and left without a
        seller rather than deleted — what happens to a departed seller's
        catalog is the operator's decision.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '204', 'seller deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{id}/invite' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    post 'Invite someone to run a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Sends an invitation to the seller's own team and moves the seller to
        `invited`. The person becomes a member when they accept, and can then
        sign in to the seller panel.

        `role_id` must name a role this seller owns; omit it for the seller's
        own admin role. Re-inviting is allowed — an invitation expires, or the
        first one goes to the wrong address.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/invite'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'invitation sent' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { email: 'seller@example.com' } }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('invited')
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/invitations' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    post 'Invite someone to a seller team' do
      tags 'Sellers'
      operationId 'sellers_invite_team_member'
      admin_sdk_example 'sellers/invitations-create'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Invites someone to join the seller's team. They become a member when
        they accept, holding `role_id` — one of the seller's roles from
        `GET /admin/sellers/{seller_id}/roles` — or the Owner role when it is
        left out. Any other role id answers 404. Unlike the seller's `invite`
        action, this leaves the seller's status unchanged, so use it to add
        people to a seller that is already approved.
      DESC
      admin_scope :write, :sellers

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      let(:seller) do
        Spree::Seller.create!(
          name: 'Sparks Audio',
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store
        )
      end
      let(:seller_id) { seller.prefixed_id }

      response '201', 'invitation sent' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { email: 'teammate@example.com' } }

        schema '$ref' => '#/components/schemas/Invitation'

        run_test! do |response|
          expect(JSON.parse(response.body)['email']).to eq('teammate@example.com')
          expect(seller.reload).to be_approved
        end
      end

      response '422', 'invalid email' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { email: 'nope' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/invitations/{id}/resend' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Invitation prefixed ID'

    patch 'Resend a seller invitation' do
      tags 'Sellers'
      admin_sdk_example 'sellers/invitations-resend'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Sends a pending invitation to the seller's team again, with a fresh
        acceptance link. The invitation's `expires_at` moves to 14 days after
        the resend, but never past 30 days after the invitation was created.
        Use it when the email never arrived. An invitation that has expired or
        was already accepted is refused with 422, so invite the person again
        instead; a revoked invitation is not found (404).
      DESC
      admin_scope :write, :sellers

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      let(:invitation) do
        Spree::Invitation.create!(
          email: 'invitee@example.com',
          resource: seller,
          role: seller.default_user_role,
          inviter: admin_user
        )
      end
      let(:seller_id) { seller.prefixed_id }
      let(:id) { invitation.prefixed_id }

      response '200', 'invitation resent' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema '$ref' => '#/components/schemas/Invitation'

        run_test! do |response|
          expect(JSON.parse(response.body)['id']).to eq(invitation.prefixed_id)
        end
      end

      response '422', 'the invitation has expired or was already accepted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before { invitation.update_column(:expires_at, 1.day.ago) }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '404', 'the invitation was revoked' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        before { invitation.destroy! }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{id}/approve' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    patch 'Approve a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Lets the seller sell. This is also the way back for one that was
        suspended or turned down, and it clears any holiday along with the
        suspension.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/approve'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      let(:body) { {} }

      response '200', 'seller approved' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }

        before { seller.update!(status: 'ready_for_review') }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('approved')
          expect(data['sellable']).to be(true)
        end
      end

      response '422', 'seller cannot be approved from its current status' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }

        before { seller.update!(status: 'approved') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{id}/reopen_onboarding' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    patch 'Send a seller back to onboarding' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Returns a seller waiting for review to onboarding, with a `note`
        saying what they have to fix. Unlike `reject`, this expects them back.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/reopen-onboarding'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'onboarding reopened' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { note: 'Returns address is a PO box' } }

        before { seller.update!(status: 'ready_for_review') }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('onboarding')
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{id}/suspend' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    patch 'Suspend a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Stops a trading seller from selling. Their catalog and history stay,
        and approving reinstates them. Use this rather than `reject` for a
        seller already on the marketplace — it says something different, and
        it can be undone.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/suspend'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'seller suspended' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { reason: 'Counterfeit goods' } }

        before { seller.update!(status: 'approved') }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('suspended')
          expect(data['sellable']).to be(false)
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{id}/reopen_onboarding' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    patch 'Send a seller back to onboarding' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Hands an application back to the seller to finish, rather than
        approving or rejecting it. Only a seller whose application is ready
        for review can be sent back, and the note says what is missing.
      DESC
      admin_scope :write, :sellers

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :body, in: :body, required: false, schema: {
        type: :object,
        properties: {
          note: { type: :string, description: 'What the seller still has to supply',
                  example: 'Your bank details do not match the registered business name.' }
        }
      }

      response '200', 'seller back in onboarding' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { note: 'Your bank details do not match the registered business name.' } }

        before { seller.update!(status: 'ready_for_review') }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('onboarding')
        end
      end

      response '422', 'the seller is not awaiting review' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { {} }

        before { seller.update!(status: 'approved') }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{id}/reject' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    patch 'Reject a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Turns down an applicant who never traded. A seller already selling is
        suspended instead; rejecting one is refused.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/reject'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'seller rejected' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { seller.prefixed_id }
        let(:body) { { reason: 'Incomplete paperwork' } }

        before { seller.update!(status: 'ready_for_review') }

        schema '$ref' => '#/components/schemas/Seller'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('rejected')
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/balances' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    get "List a seller's balances" do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Where one seller stands with the marketplace, one row per currency:
        what they have earned (completed transfers, refund reversals
        included), what has been paid to them, what is still owed, and
        earnings the payout provider has not yet confirmed.

        Computed from the ledger rather than stored, so the rows carry no id.
      DESC
      admin_scope :read, :payouts

      admin_sdk_example 'sellers/balances'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true

      response '200', 'balances listed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { seller.prefixed_id }

        before { create_transfer }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/SellerBalance' } },
                 meta: {
                   type: :object,
                   description: 'The payout provider that pays this seller.',
                   properties: {
                     payout_provider: {
                       type: :object,
                       properties: {
                         id: { type: :string, example: 'system' },
                         name: { type: :string, example: 'System' },
                         available: { type: :boolean },
                         requires_payout_account: { type: :boolean },
                         sends_payouts: { type: :boolean, description: 'Whether settling sends the money to the seller.' },
                         default: { type: :boolean }
                       },
                       required: %w[id name available requires_payout_account sends_payouts default]
                     }
                   },
                   required: %w[payout_provider]
                 }
               },
               required: %w[data meta]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.first).to include('seller_id' => seller.prefixed_id, 'currency' => 'USD', 'balance' => '40.00')
        end
      end

      response '404', 'seller not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { 'sel_nonexistent' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/payouts' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    post 'Settle a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Sweeps everything this seller is owed into a payout — one per currency,
        since nothing is ever converted between them.

        This is what the `manual` payout interval means: the scheduled sweep
        runs on each seller's own interval and skips anyone set to `manual`,
        leaving the operator to decide when. It also settles any other seller
        early.

        It records the settlement rather than sending money: the built-in
        provider waits to be told the bank transfer went out, which is
        `PATCH /api/v3/admin/seller_payouts/{id}/complete`.

        Answers `422` when there is nothing to settle — no payout account,
        nothing unsettled, or a balance below the seller's minimum.

        Pass `payout_provider` with the provider the operator confirmed, as
        `GET /api/v3/admin/sellers/{seller_id}/balances` names it. When the
        store has switched provider since, it answers `409` and settles
        nothing, so the operator can confirm again.
      DESC
      admin_scope :write, :payouts

      admin_sdk_example 'sellers/settle'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :body, in: :body, required: false, schema: {
        type: :object,
        properties: {
          payout_provider: { type: :string, description: 'The payout provider the operator confirmed. Settles nothing when the store uses another.',
                             example: 'system' }
        }
      }

      response '201', 'seller settled' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { seller.prefixed_id }
        let(:body) { { payout_provider: 'system' } }

        before { create_transfer }

        schema type: :object,
               properties: {
                 data: { type: :array, items: { '$ref' => '#/components/schemas/SellerPayout' } }
               },
               required: %w[data]

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.first['amount']).to eq('40.00')
        end
      end

      response '409', 'the store switched payout provider since the operator confirmed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { seller.prefixed_id }
        let(:body) { { payout_provider: 'stripe' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['code']).to eq('payout_provider_changed')
        end
      end

      response '422', 'nothing to settle' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { seller.prefixed_id }
        let(:body) { {} }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/requirement_submissions' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'

    get "List a seller's requirement submissions" do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'What this seller submitted against the marketplace requirements, with the review decision on each.'
      admin_scope :read, :sellers

      admin_sdk_example 'sellers/requirement-submissions/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      filter_parameters_for

      response '200', 'submissions listed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { seller.prefixed_id }
        let!(:submission) do
          Spree::SellerRequirementSubmission.create!(
            requirement: Spree::SellerRequirements::Attestation.create!(name: 'Confirm your return policy'),
            seller: seller
          )
        end

        schema SwaggerSchemaHelpers.paginated('SellerRequirementSubmission')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |item| item['id'] }).to eq([submission.prefixed_id])
        end
      end
    end

    post 'Waive a requirement for a seller' do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Excuses this one seller from a requirement the marketplace asks of
        everyone, recorded as a `waived` submission. The operator never
        submits on the seller's behalf: this endpoint only waives.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/requirement-submissions/waive'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'requirement waived' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_id) { seller.prefixed_id }
        let(:requirement) { Spree::SellerRequirements::OperatorReview.create!(store: store, name: 'VAT number check') }
        let(:body) { { requirement_id: requirement.prefixed_id, review_note: 'Verified offline' } }

        schema '$ref' => '#/components/schemas/SellerRequirementSubmission'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('waived')
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/requirement_submissions/{id}/accept' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Requirement submission ID'

    let(:seller_id) { seller.prefixed_id }
    let(:submission) do
      Spree::SellerRequirementSubmission.create!(
        seller: seller,
        requirement: Spree::SellerRequirements::OperatorReview.create!(store: store, name: 'VAT number check')
      )
    end
    let(:id) { submission.prefixed_id }

    patch "Accept a seller's submission" do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Marks what the seller submitted as meeting the requirement.'
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/requirement-submissions/accept'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for(required: false)

      response '200', 'submission accepted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { review_note: 'VAT number verified' } }

        schema '$ref' => '#/components/schemas/SellerRequirementSubmission'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('accepted')
        end
      end
    end
  end

  path '/api/v3/admin/sellers/{seller_id}/requirement_submissions/{id}/reject' do
    parameter name: :seller_id, in: :path, type: :string, required: true, description: 'Seller prefixed ID'
    parameter name: :id, in: :path, type: :string, required: true, description: 'Requirement submission ID'

    let(:seller_id) { seller.prefixed_id }
    let(:submission) do
      Spree::SellerRequirementSubmission.create!(
        seller: seller,
        requirement: Spree::SellerRequirements::OperatorReview.create!(store: store, name: 'VAT number check')
      )
    end
    let(:id) { submission.prefixed_id }

    patch "Reject a seller's submission" do
      tags 'Sellers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Turns down what the seller submitted. `review_note` is the reason sent
        back to the seller, who can then submit again.
      DESC
      admin_scope :write, :sellers

      admin_sdk_example 'sellers/requirement-submissions/reject'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for(required: false)

      response '200', 'submission rejected' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { review_note: 'The VAT number does not match the company name' } }

        schema '$ref' => '#/components/schemas/SellerRequirementSubmission'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to eq('rejected')
        end
      end
    end
  end

  path '/api/v3/admin/seller_transfers' do
    get 'List seller transfers' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The fund ledger: what each seller earned from an order, and any
        reversals. Read-only, since fulfilment and refunds write it.
      DESC
      admin_scope :read, :payouts

      admin_sdk_example 'seller-transfers/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      filter_parameters_for

      response '200', 'transfers listed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let!(:transfer) { create_transfer }

        schema SwaggerSchemaHelpers.paginated('SellerTransfer')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |item| item['id'] }).to include(transfer.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/admin/seller_payouts' do
    get 'List seller payouts' do
      tags 'Sellers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Settlements to sellers, each batching the transfers that had
        accumulated since the last. `pending` and `processing` payouts are
        still owed; `completed` ones reached the seller.
      DESC
      admin_scope :read, :payouts

      admin_sdk_example 'seller-payouts/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :page, in: :query, type: :integer, required: false, description: 'Page number'
      parameter name: :limit, in: :query, type: :integer, required: false, description: 'Records per page (max 100)'
      filter_parameters_for

      response '200', 'payouts listed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let!(:seller_payout) do
          Spree::SellerPayout.create!(
            provider: 'Spree::PayoutProvider::System',
            seller: seller,
            store: store,
            amount: 40,
            currency: 'USD'
          )
        end

        schema SwaggerSchemaHelpers.paginated('SellerPayout')

        run_test! do |response|
          data = JSON.parse(response.body)['data']
          expect(data.map { |item| item['id'] }).to include(seller_payout.prefixed_id)
        end
      end
    end
  end

  path '/api/v3/admin/seller_payouts/{id}/complete' do
    parameter name: :id, in: :path, type: :string, required: true, description: 'Seller payout prefixed ID'

    patch 'Mark a payout paid' do
      tags 'Sellers'
      agent_tool false, reason: 'Settles a payout against the payment provider, reconciling against provider state an agent cannot see.'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Records that the money reached the seller, which is what debits their
        balance — a balance is earnings less *completed* settlements.

        This is the step the built-in provider waits for: it files the
        settlement when the payout is created and expects an operator to say
        the bank transfer went out. A connected provider marks its own payouts
        paid when its webhook reports the money landed.

        Send the provider's own id for the transfer as `reference` when there
        is one. Completing a payout that is already complete answers `200`
        without recording it twice, so a redelivered webhook or a double click
        is safe.
      DESC
      admin_scope :write, :payouts

      admin_sdk_example 'seller-payouts/complete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '200', 'payout completed' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:seller_payout) do
          Spree::SellerPayout.create!(
            provider: 'Spree::PayoutProvider::System',
            seller: seller,
            store: store,
            amount: 40,
            currency: 'USD'
          )
        end
        let(:id) { seller_payout.prefixed_id }
        let(:body) { { reference: 'TRF-8842' } }

        schema '$ref' => '#/components/schemas/SellerPayout'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('completed')
          expect(data['reference']).to eq('TRF-8842')
        end
      end

      response '404', 'payout not found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { 'payout_missing' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
