module Spree
  module Api
    module V3
      module Store
        module Customer
          # Confirms a customer's email address with the emailed token, and
          # sends that email again. Only customers whose registered company
          # waits for it are ever emailed; an ordinary account needs no
          # confirmation.
          class EmailConfirmationsController < Store::BaseController
            allow_guest_storefront_access!
            rate_limit to: Spree::Api::Config[:rate_limit_email_confirmation],
                       within: Spree::Api::Config[:rate_limit_window].seconds,
                       store: Rails.cache,
                       by: :client_ip,
                       with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_email_confirmation]) }
            # Counted for every address, with an account or not, so reaching
            # the limit says nothing about which addresses have one.
            rate_limit to: Spree::Api::Config[:rate_limit_email_confirmation_per_address],
                       within: 1.hour,
                       store: Rails.cache,
                       only: :create,
                       name: 'address',
                       by: -> { Digest::SHA256.hexdigest("#{current_store.id}:#{submitted_email.downcase(:fold)}") },
                       with: -> { render_rate_limited(limit: Spree::Api::Config[:rate_limit_email_confirmation_per_address], retry_after: 1.hour) }
            rate_limit_per_server_key 'email_confirmation'

            skip_before_action :authenticate_user

            request_params 'RequestEmailConfirmationParams', action: :create do |body|
              body.attribute :email, :string,
                             required: true,
                             format: :email,
                             example: 'customer@example.com',
                             description: 'The address to send the confirmation link to.'
            end

            # POST /api/v3/store/email_confirmations
            def create
              customer = current_store.customers.lookup_by_email(submitted_email)
              # MySQL also finds an address typed with other accents, which the
              # limit above counts apart.
              customer = nil unless customer&.email.to_s.casecmp?(submitted_email)
              Spree.customer_request_email_confirmation_workflow.call(customer: customer, store: current_store) if customer

              # The same answer whether or not anything was sent, so it never
              # says which addresses have an account.
              render json: { message: I18n.t('spree.api.email_confirmation_requested') }, status: :accepted
            end

            # PATCH /api/v3/store/email_confirmations/:id
            #
            # Signs nobody in: the token proves who reads the mailbox, and
            # someone else may have created the account.
            def update
              customer = current_store.customers.find_by_token_for(:email_confirmation, params[:id])
              return render_token_invalid unless customer

              result = Spree.customer_confirm_email_workflow.call(customer: customer, email: customer.email)
              result.success? ? head(:no_content) : render_token_invalid
            end

            private

            # Normalized as the customer lookup does, so padding an address with
            # other kinds of whitespace doesn't start a new count for it.
            def submitted_email
              Spree.customer_class.normalize_value_for(:email, string_param(:email)).to_s
            end

            def render_token_invalid
              render_error(
                code: ERROR_CODES[:email_confirmation_token_invalid],
                message: I18n.t('spree.api.email_confirmation_token_invalid'),
                status: :unprocessable_content
              )
            end
          end
        end
      end
    end
  end
end
