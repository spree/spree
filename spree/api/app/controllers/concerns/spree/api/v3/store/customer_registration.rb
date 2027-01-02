module Spree
  module Api
    module V3
      module Store
        # What the endpoints that create a customer account share: the body as
        # Spree::Customers::Create arguments, and the session a new customer
        # starts with.
        module CustomerRegistration
          extend ActiveSupport::Concern

          private

          # @param attributes [ActionController::Parameters] the permitted body
          # @return [Hash]
          def registration_arguments(attributes)
            {
              # Records that the storefront's terms box was ticked. Read from
              # params rather than permitted: it is evidence the workflow acts
              # on, not an attribute of the customer row.
              terms_of_service: params[:terms_of_service],
              # Where and from what the agreement was made. A consent record
              # without them says only that someone ticked a box. The user agent
              # is cut to what the column holds: MySQL refuses a longer one.
              **request_env_for_token,
              **attributes.except(:custom_fields).to_h.symbolize_keys,
              # Always a list, so a registration that names no fields is still
              # refused when the store requires one.
              custom_fields: attributes[:custom_fields] || []
            }
          end

          # Only ever for an account this request created: it asks for no proof
          # that the caller owns the account. The tokens are nil while the store
          # waits for the customer to confirm their email address.
          #
          # @param customer [Spree.customer_class]
          # @return [Hash]
          def new_customer_session(customer)
            signed_in = !customer.email_confirmation_required?
            refresh_token = if signed_in
                              Spree::RefreshToken.create_for(customer, audience: JwtAuthentication::JWT_AUDIENCE_STORE,
                                                                       request_env: request_env_for_token)
                            end

            {
              token: (generate_jwt(customer) if signed_in),
              refresh_token: refresh_token&.token,
              user: Spree.api.customer_serializer.new(customer, params: serializer_params).to_h
            }
          end
        end
      end
    end
  end
end
