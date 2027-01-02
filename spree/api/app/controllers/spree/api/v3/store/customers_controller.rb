module Spree
  module Api
    module V3
      module Store
        class CustomersController < Store::BaseController
          include Spree::Api::V3::CurrentPasswordConfirmation
          include Spree::Api::V3::Store::CustomerRegistration
          include Spree::Api::V3::Store::CompanyRegistration

          allow_guest_storefront_access!
          rate_limit to: Spree::Api::Config[:rate_limit_register],
                     within: Spree::Api::Config[:rate_limit_window].seconds,
                     store: Rails.cache, only: :create, by: :client_ip,
                     with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_register]) }
          rate_limit_per_server_key 'register', only: :create

          skip_before_action :authenticate_user, only: [:create]
          prepend_before_action :require_authentication!, only: [:show, :update]

          request_params 'RegisterParams', action: :create do |body|
            body.attribute :email, :string, required: true, format: :email, example: 'newuser@example.com'
            body.attribute :password, :string, required: true, example: 'password123'
            body.attribute :password_confirmation, :string, example: 'password123'
            body.include_attributes Spree::Api::V3::Store::CustomerFieldsRequestSchema
            body.attribute :terms_of_service, :boolean,
              permit: false,
              description: "Whether the customer ticked the storefront's terms of service box. Recorded as their consent."
            body.attribute :company, :object, shape: CompanyRegistrationRequestSchema, nullable: true, description: <<~TEXT.squish
              A company to register with the account, with the customer as its Admin. Both are created, or neither.
              Refused unless the store turned `company_registration` on.
            TEXT
          end

          request_params 'UpdateCustomerParams', action: :update do |body|
            body.attribute :email, :string, format: :email, example: 'customer@example.com'
            body.attribute :password, :string,
              description: 'Changing it signs the customer out everywhere: every refresh token is revoked, so sign in again once the access token expires.'
            body.attribute :password_confirmation, :string
            body.attribute :current_password, :string,
              description: 'Required when changing the email or the password.'
            body.include_attributes Spree::Api::V3::Store::CustomerFieldsRequestSchema
          end

          # POST /api/v3/store/customers
          # Registration runs through the customer_create_workflow (password
          # requirement, newsletter-subscriber linking, registration policy
          # hooks); starting the session is an HTTP concern and stays in the API.
          # Where the store requires a confirmed email address, the customer
          # gets the link instead of a session. A company sent along is
          # registered in the same transaction, so it needs no session either.
          def create
            result = Spree.customer_create_workflow.call(
              store: current_store,
              **registration_arguments(permitted_params.except(:company)),
              **new_company_arguments
            )
            return render_registration_error(result) if result.failure?

            customer = result.value
            payload = new_customer_session(customer)

            if registering_company?
              payload[:company] = serialize_new_company(customer)
            else
              # Registering a company has asked for the email already.
              Spree.customer_request_email_confirmation_workflow.call(customer: customer, store: current_store)
            end

            render json: payload, status: :created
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

          def registering_company?
            !params[:company].nil?
          end

          # Anything sent as the company that is no object has no name, so the
          # workflow refuses it rather than creating the account alone.
          def new_company_arguments
            return {} unless registering_company?
            return { company: { name: nil } } unless params[:company].is_a?(ActionController::Parameters)

            { company: company_registration_arguments(permitted_params[:company], raw: params[:company]) }
          end

          # Read as its new Admin, who the request itself doesn't name.
          def serialize_new_company(customer)
            policy = Spree.storefront_access_policy_class.new(user: customer, store: current_store)

            Spree.api.company_serializer.new(
              customer.registered_companies.first,
              params: serializer_params.merge(user: customer, storefront_access_policy: policy)
            ).to_h
          end

          # What is wrong with the company is reported under `company.`, so a
          # form knows which half to show it beside.
          def render_registration_error(result)
            errors = result.error.value
            return render_result_error(result) unless result.value == :company && errors.is_a?(ActiveModel::Errors)
            return render_result_error(result) if errors.of_kind?(:base, :company_registration_disabled)

            render_error(
              code: ERROR_CODES[:validation_error],
              message: errors.full_messages.to_sentence,
              status: :unprocessable_content,
              details: format_validation_details(errors).transform_keys { |attribute| "company.#{attribute}" }
            )
          end

          # Both default addresses live in one table, so they are fetched in one
          # query rather than one each.
          def preload_default_addresses
            ActiveRecord::Associations::Preloader.new(records: [current_user], associations: %i[bill_address ship_address]).call
          end

          def sensitive_update?
            (params[:email].present? && params[:email] != current_user.email) ||
              (params.key?(:password) && params[:password] != '')
          end
        end
      end
    end
  end
end
