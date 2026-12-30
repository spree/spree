# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Email Confirmations API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:customer) { create_customer(email: 'customer@example.com') }

  path '/api/v3/store/email_confirmations' do
    post 'Request an email confirmation' do
      tags 'Authentication'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Sends the confirmation email again to a customer the store requires to confirm their
        email address: signing in, or `pricing_access`, answers `email_confirmation_required`.
        The first email is sent when they sign up, or when they register a company. Always returns
        202 Accepted with the same answer, whether or not an email was sent, to prevent email enumeration.
        Limited per visitor and per email address.
      DESC

      sdk_example 'customer-email-confirmations/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      request_body_for

      response '202', 'request accepted' do
        let(:'x-spree-api-key') { api_key.token }
        let(:body) { { email: customer.email } }

        schema type: :object,
               properties: {
                 message: { type: :string }
               }

        run_test! do |response|
          expect(JSON.parse(response.body)['message']).to be_present
        end
      end

      response '401', 'missing API key' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:body) { { email: customer.email } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end

  path '/api/v3/store/email_confirmations/{token}' do
    patch 'Confirm an email address' do
      tags 'Authentication'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Confirms the customer's email address with the token from the email. They can then sign
        in, and a company they registered may trade once it is active. Signs nobody in. A token works once,
        expires after a day by default, and stops working when the customer changes their email.
        Send this when the person presses a button, never on page load: mail scanners open links.
      DESC

      sdk_example 'customer-email-confirmations/confirm'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :token, in: :path, type: :string, required: true,
                description: 'Confirmation token from the email'

      response '204', 'email confirmed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:token) { customer.generate_token_for(:email_confirmation) }

        run_test!
      end

      response '422', 'invalid, used or expired token' do
        let(:'x-spree-api-key') { api_key.token }
        let(:token) { 'invalid-token' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['code']).to eq('email_confirmation_token_invalid')
        end
      end

      response '401', 'missing API key' do
        let(:'x-spree-api-key') { 'invalid' }
        let(:token) { 'some-token' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
