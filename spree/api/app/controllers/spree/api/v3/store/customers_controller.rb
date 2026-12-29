module Spree
  module Api
    module V3
      module Store
        class CustomersController < Store::BaseController
          include Spree::Api::V3::CurrentPasswordConfirmation
          include Spree::Api::V3::Store::CompanyRegistration

          allow_guest_storefront_access!
          rate_limit to: Spree::Api::Config[:rate_limit_register],
                     within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache, only: :create, by: :client_ip,
                     with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_register]) }
          rate_limit_per_server_key 'register', only: :create

          skip_before_action :authenticate_user, only: [:create]
          prepend_before_action :require_authentication!, only: [:show, :update]

          CUSTOMER_FIELDS = Spree::Api::V3::RequestSchema.new do |schema|
            schema.attribute :first_name, :string, example: 'John'
            schema.attribute :last_name, :string, example: 'Doe'
            schema.attribute :phone, :string, example: '+1 555 123 4567'
            schema.attribute :accepts_email_marketing, :boolean
            schema.attribute :metadata, :hash, description: 'Write-only key-value metadata.'
            schema.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
              Values for the customer fields shoppers fill in, listed by `GET /store/custom_field_definitions?q[resource_type_eq]=customer`.
              Each is checked against its field's rules; an unknown key is refused, and a required field cannot be left out
              at registration or blanked later. Fields not named keep their values.
            TEXT
          end

          request_params 'RegisterParams', action: :create do |body|
            body.attribute :email, :string, required: true, format: :email, example: 'newuser@example.com'
            body.attribute :password, :string, required: true, example: 'password123'
            body.attribute :password_confirmation, :string, example: 'password123'
            body.include_attributes CUSTOMER_FIELDS
            body.attribute :terms_of_service, :boolean,
              permit: false,
              description: "Whether the customer ticked the storefront's terms of service box. Recorded as their consent."
            body.attribute :company, :object, permit: false, shape: Spree::Api::V3::Store::CompanyRegistrationRequestSchema,
                                              description: <<~TEXT.squish
                                                A company to register together with the account, for a single business sign-up form.
                                                The customer becomes its Admin. If either is refused, neither is created, and the
                                                company's errors are listed under `company.`, such as `company.name`.
                                              TEXT
          end

          request_params 'UpdateCustomerParams', action: :update do |body|
            body.attribute :email, :string, format: :email, example: 'customer@example.com'
            body.attribute :password, :string,
              description: 'Changing it signs the customer out everywhere: every refresh token is revoked, so sign in again once the access token expires.'
            body.attribute :password_confirmation, :string
            body.attribute :current_password, :string,
              description: 'Required when changing the email or the password.'
            body.include_attributes CUSTOMER_FIELDS
          end

          # POST /api/v3/store/customers
          # Registration runs through the customer_create_workflow seam
          # (password requirement, newsletter-subscriber linking, registration
          # policy hooks); token issuance is an HTTP session concern and
          # stays here.
          def create
            result = Spree.customer_create_workflow.call(
              store: current_store,
              # Records that the storefront's terms box was ticked. Read from
              # params rather than permitted: it is evidence the workflow acts
              # on, not an attribute of the customer row.
              terms_of_service: params[:terms_of_service],
              # Where and from what the agreement was made. A consent record
              # without them says only that someone ticked a box.
              ip_address: client_ip,
              user_agent: request.user_agent,
              **permitted_params.except(:current_password, :custom_fields).to_h.symbolize_keys,
              # Always a list, so a registration that names no fields is still
              # refused when the store requires one.
              custom_fields: permitted_params[:custom_fields] || [],
              company: (company_registration(params[:company]) unless params[:company].nil?)
            )

            if result.success?
              user = result.value
              refresh_token = Spree::RefreshToken.create_for(user, audience: JWT_AUDIENCE_STORE, request_env: request_env_for_token)
              render json: {
                token: generate_jwt(user),
                refresh_token: refresh_token.token,
                user: user_serializer.new(user, params: serializer_params).to_h
              }, status: :created
            else
              render_result_error(result)
            end
          end

          # GET /api/v3/store/customer
          def show
            preload_default_addresses
            render json: serialize_resource(current_user)
          end

          # PATCH /api/v3/store/customer
          def update
            return render_current_password_invalid if sensitive_update? && !valid_current_password?

            update_params = permitted_params.except(:current_password, :custom_fields)
            current_user.consent_source = Spree::ConsentRecord::ACCOUNT
            current_user.storefront_custom_field_values = permitted_params[:custom_fields] if permitted_params.key?(:custom_fields)

            if current_user.update(update_params)
              # A password change is how a customer takes a stolen session
              # back, so no refresh token issued before it may outlive it —
              # the reset flow does the same.
              Spree::RefreshToken.revoke_all_for(current_user) if update_params.key?(:password) && current_user.saved_change_to_password_digest?
              render json: serialize_resource(current_user)
            else
              render_errors(current_user.errors)
            end
          end

          protected

          def serializer_class
            Spree.api.customer_serializer
          end

          def serializer_params
            {
              store: current_store,
              locale: current_locale,
              currency: current_currency,
              user: current_user,
              includes: [],
              expand: expand_list,
              hide_prices: hide_prices?
            }
          end

          def permitted_params
            params.permit(*declared_permitted_attributes)
          end

          private

          # Both default addresses live in one table, so they are fetched in one
          # query rather than one each.
          def preload_default_addresses
            ActiveRecord::Associations::Preloader.new(records: [current_user], associations: %i[bill_address ship_address]).call
          end

          def sensitive_update?
            (params[:email].present? && params[:email] != current_user.email) ||
              (params.key?(:password) && params[:password] != '')
          end

          def user_serializer
            Spree.api.customer_serializer
          end
        end
      end
    end
  end
end
