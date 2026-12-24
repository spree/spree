# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Seller Requirement Submissions API', type: :request, swagger_doc: 'api-reference/seller.yaml' do
  use_record_fixtures

  include_context 'API v3 Seller'

  # The seeded role rather than the shared context's products-only one — this
  # is what a member of a seller's team actually holds on their own seller.
  let(:seller_role) { seller.default_user_role }

  let(:requirement) { Spree::SellerRequirements::Attestation.create!(name: 'Confirm your return policy', store: store) }

  path '/api/v3/seller/requirements/{requirement_id}/submissions' do
    parameter name: :requirement_id, in: :path, type: :string,
              description: 'Requirement ID, as returned by `GET /api/v3/seller/onboarding`'

    post 'Submit against a requirement' do
      tags 'Onboarding'
      consumes 'application/json'
      produces 'application/json'
      security [bearer_auth: []]
      description <<~DESC
        What the seller says about one requirement: an attestation they tick, a
        document they upload, a reference they paste.

        Create only. A submission records what was said and when, so a seller who
        needs to correct something submits again rather than editing, and the
        latest one counts.

        `file_signed_id` is the `signed_id` returned by
        `POST /api/v3/seller/files`, so the bytes are already in storage
        by the time this runs.

        An attestation is accepted on the spot; a requirement the operator
        reviews comes back `pending`.
      DESC

      seller_sdk_example 'requirement-submissions/create'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true
      request_body_for

      response '201', 'submission recorded' do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:requirement_id) { requirement.prefixed_id }
        let(:body) { { note: 'Confirmed.' } }

        schema '$ref' => '#/components/schemas/RequirementSubmission'

        run_test! do |response|
          expect(JSON.parse(response.body)['status']).to be_present
        end
      end

      response '404', "a requirement belonging to another marketplace" do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:requirement_id) do
          Spree::SellerRequirements::Attestation.create!(
            name: 'Confirm your return policy',
            store: spree_stores(:other)
          ).prefixed_id
        end
        let(:body) { { note: 'Confirmed.' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/seller/requirement_submissions/{id}/download' do
    parameter name: :id, in: :path, type: :string, description: 'Submission ID'

    get 'Download a submitted document' do
      tags 'Onboarding'
      produces 'application/octet-stream'
      security [bearer_auth: []]
      description <<~DESC
        Streams the file attached to one of this seller's submissions.

        Served through the API rather than from a storage URL on purpose: these
        are identity and registration documents, so every read is authorized
        against the acting seller. Another seller's submission answers `404`.
      DESC

      seller_sdk_example 'requirement-submissions/download'

      parameter name: 'X-Spree-Seller-Id', in: :header, type: :string, required: true

      response '404', "another seller's submission" do
        let(:Authorization) { "Bearer #{seller_jwt_token}" }
        let(:'X-Spree-Seller-Id') { seller.prefixed_id }
        let(:other_seller) { spree_sellers(:northwind) }
        let(:id) do
          Spree::SellerRequirementSubmission.create!(seller: other_seller, requirement: requirement).prefixed_id
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
