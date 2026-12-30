# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Customers API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  include_context 'API v3 Store'

  let(:existing_user) { create_customer(email: 'existing@example.com', password: 'password123') }

  path '/api/v3/store/customers' do
    post 'Register a new customer' do
      tags 'Customers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: []]
      description <<~DESC
        Creates a new customer account and signs the customer in.

        When the store turned `require_customer_email_confirmation` on, nobody is signed in:
        `token` and `refresh_token` are `null`, and Spree emails the customer a link to confirm
        their address. Until they use it, signing in is refused with `email_confirmation_required`.
      DESC

      sdk_example 'customers/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      request_body_for

      response '201', 'registration successful' do
        let(:'x-spree-api-key') { api_key.token }
        let(:body) do
          {
            email: 'newuser@example.com',
            password: 'password123',
            first_name: 'John',
            last_name: 'Doe',
            phone: '+1234567890',
            accepts_email_marketing: true,
            metadata: { source: 'storefront' }
          }
        end

        schema '$ref' => '#/components/schemas/CustomerRegistration'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['token']).to be_present
          expect(data['user']).to be_present

          # Verify user was created with all fields
          new_user = Spree.customer_class.find_by(email: 'newuser@example.com')
          expect(new_user).to be_present
          expect(new_user.first_name).to eq('John')
          expect(new_user.phone).to eq('+1234567890')
          expect(new_user.accepts_email_marketing).to eq(true)
          expect(new_user.metadata).to eq({ 'source' => 'storefront' })
        end
      end

      response '422', 'email already taken or malformed' do
        let(:'x-spree-api-key') { api_key.token }
        let(:body) do
          {
            email: existing_user.email,
            password: 'password123'
          }
        end

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['error']['code']).to eq('validation_error')
        end

        context 'with a malformed email' do
          let(:body) { { email: 'not-an-email', password: 'password123' } }

          run_test! do |response|
            data = JSON.parse(response.body)
            expect(data['error']['code']).to eq('validation_error')
            expect(data['error']['details']).to have_key('email')
            expect(Spree.customer_class.find_by(email: 'not-an-email')).to be_nil
          end
        end
      end
    end
  end

  path '/api/v3/store/customers/me' do
    get 'Get current customer profile' do
      tags 'Customers'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns the profile of the currently authenticated customer'

      sdk_example 'customers/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true,
                description: 'Bearer JWT token'
      parameter name: :fields, in: :query, type: :string, required: false,
                description: 'Comma-separated list of fields to include (e.g., name,slug,price). id is always included.'

      response '200', 'profile found' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }

        schema '$ref' => '#/components/schemas/Customer'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['email']).to eq(user.email)
        end
      end

      response '401', 'unauthorized - no token' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { '' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end

      response '401', 'unauthorized - invalid token' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { 'Bearer invalid_token' }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end

    patch 'Update current customer profile' do
      tags 'Customers'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Updates the profile of the currently authenticated customer'

      sdk_example 'customers/update'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '200', 'profile updated' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { first_name: 'Updated', last_name: 'Name' } }

        schema '$ref' => '#/components/schemas/Customer'

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['first_name']).to eq('Updated')
          expect(data['last_name']).to eq('Name')
        end
      end

      response '422', 'validation error' do
        let(:'x-spree-api-key') { api_key.token }
        let(:'Authorization') { "Bearer #{jwt_token}" }
        let(:body) { { email: '' } }

        schema '$ref' => '#/components/schemas/ErrorResponse'

        run_test!
      end
    end
  end
end
