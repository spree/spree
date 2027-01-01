module Spree
  module Api
    module V3
      module ErrorHandler
        extend ActiveSupport::Concern

        # Stripe-style error codes for consistent API error responses
        ERROR_CODES = {
          # Authentication & authorization errors
          authentication_required: 'authentication_required',
          authentication_failed: 'authentication_failed',
          access_denied: 'access_denied',
          invalid_token: 'invalid_token',
          invalid_provider: 'invalid_provider',
          invalid_refresh_token: 'invalid_refresh_token',
          # Distinct from authentication_failed: the person proved who they are to
          # the identity provider, but no account here is authorized for them.
          account_not_provisioned: 'account_not_provisioned',
          # The person proved who they are, but the account has been switched
          # off (Spree::AccountDeactivation).
          account_deactivated: 'account_deactivated',
          invalid_oauth_state: 'invalid_oauth_state',
          current_password_invalid: 'current_password_invalid',
          password_reset_token_invalid: 'password_reset_token_invalid',
          email_confirmation_token_invalid: 'email_confirmation_token_invalid',
          email_confirmation_required: 'email_confirmation_required',
          redirect_url_not_allowed: 'redirect_url_not_allowed',

          # Resource errors
          record_not_found: 'record_not_found',
          resource_invalid: 'resource_invalid',

          # The company named in X-Spree-Company: not one this customer may buy
          # for, or one that may not trade now
          company_not_permitted: 'company_not_permitted',
          company_not_active: 'company_not_active',

          # Tax details sent for a division, or for a denied or closed company
          company_not_legal_entity: 'company_not_legal_entity',
          company_closed: 'company_closed',

          # The company has as many certificates waiting as it may, or this one
          # can no longer be taken back
          tax_exemption_certificate_limit_reached: 'tax_exemption_certificate_limit_reached',
          tax_exemption_certificate_not_withdrawable: 'tax_exemption_certificate_not_withdrawable',

          # The store does not let customers register companies
          company_registration_disabled: 'company_registration_disabled',

          # Company invitation errors: a real token that can no longer be
          # accepted, by the invitation's status
          company_invitation_accepted: 'company_invitation_accepted',
          company_invitation_revoked: 'company_invitation_revoked',
          company_invitation_expired: 'company_invitation_expired',

          # Channel errors
          channel_mismatch: 'channel_mismatch',
          channel_inactive: 'channel_inactive',

          # Cart errors
          cart_not_found: 'cart_not_found',
          cart_cannot_transition: 'cart_cannot_transition',
          cart_empty: 'cart_empty',
          cart_invalid_state: 'cart_invalid_state',
          cart_already_updated: 'cart_already_updated',
          # The total moved before payment was asked for; ask again once the buyer saw it
          cart_changed: 'cart_changed',
          cart_cannot_complete: 'cart_cannot_complete',

          # Order errors
          order_not_found: 'order_not_found',
          order_cannot_complete: 'order_cannot_complete',
          discount_not_editable: 'discount_not_editable',

          # Line item errors
          line_item_not_found: 'line_item_not_found',
          variant_not_found: 'variant_not_found',
          insufficient_stock: 'insufficient_stock',
          invalid_quantity: 'invalid_quantity',
          invalid_price: 'invalid_price',
          invalid_money_format: 'invalid_money_format',
          price_override_not_allowed: 'price_override_not_allowed',

          # Validation errors
          validation_error: 'validation_error',
          invalid_preferences: 'invalid_preferences',
          parameter_missing: 'parameter_missing',
          parameter_invalid: 'parameter_invalid',

          # Payment errors
          payment_failed: 'payment_failed',
          payment_processing_error: 'payment_processing_error',
          payment_returned: 'payment_returned',
          gateway_error: 'gateway_error',
          agent_payment_test_unsupported: 'agent_payment_test_unsupported',
          agent_instrument_not_accepted: 'agent_instrument_not_accepted',

          # Gift card errors
          gift_card_not_found: 'gift_card_not_found',
          gift_card_expired: 'gift_card_expired',
          gift_card_already_redeemed: 'gift_card_already_redeemed',

          # Digital download errors
          attachment_missing: 'attachment_missing',
          download_unauthorized: 'download_unauthorized',
          digital_link_expired: 'digital_link_expired',
          download_limit_exceeded: 'download_limit_exceeded',

          # Storefront errors
          storefront_sync_off: 'storefront_sync_off',
          storefront_key_changed: 'storefront_key_changed',

          # Export errors
          export_not_ready: 'export_not_ready',

          # Product feed errors
          feed_not_ready: 'feed_not_ready',

          # Email template errors
          email_template_stale: 'email_template_stale',
          email_template_invalid: 'email_template_invalid',
          email_template_no_sample: 'email_template_no_sample',

          # Seller payout errors
          payout_provider_changed: 'payout_provider_changed',

          # Rate limiting errors
          rate_limit_exceeded: 'rate_limit_exceeded',

          # Idempotency errors
          idempotency_key_reused: 'idempotency_key_reused',
          idempotency_key_in_progress: 'idempotency_key_in_progress',

          # Request errors
          request_too_large: 'request_too_large',
          # The path names an API version this release no longer serves (v1, v2).
          api_version_removed: 'api_version_removed',

          # Tax engine errors — the same two codes the completion workflow
          # reports, so a client sees one vocabulary wherever tax failed.
          tax_provider_unavailable: 'tax_provider_unavailable',
          tax_calculation_refused: 'tax_calculation_refused',

          # The store's pricing provider could not confirm a price
          provider_unavailable: 'provider_unavailable',

          # General errors
          processing_error: 'processing_error',
          invalid_request: 'invalid_request'
        }.freeze

        included do
          # Override base controller error handlers
          rescue_from ActiveRecord::RecordNotFound, with: :handle_record_not_found
          rescue_from CanCan::AccessDenied, with: :handle_access_denied
          rescue_from Spree::Storefront::AccessDenied, with: :handle_access_denied
          rescue_from Spree::Storefront::SignInRequired, with: :handle_sign_in_required
          rescue_from Spree::Core::GatewayError, with: :handle_gateway_error
          rescue_from Spree::AgentPayments::InstrumentNotAccepted, with: :handle_agent_instrument_not_accepted
          # The backstop for every path that prices tax. Cart updates and
          # completion answer for themselves, with a message shaped to what the
          # customer was doing; anything else — adding an item, changing a
          # quantity, a recalculation — reaches here rather than escaping as a
          # 500 with an HTML body that a storefront cannot tell from a bug.
          rescue_from Spree::Tax::ProviderError, with: :handle_tax_provider_error
          rescue_from ActionController::ParameterMissing, with: :handle_parameter_missing
          rescue_from ActiveRecord::RecordInvalid, with: :handle_record_invalid
          rescue_from Spree::Preferences::InvalidPreferences, with: :handle_invalid_preferences
          rescue_from Spree::RansackableAttributes::InvalidFilter, with: :handle_invalid_filter
          rescue_from ActiveRecord::RecordNotSaved, with: :handle_record_not_saved
          rescue_from ArgumentError, with: :handle_argument_error
          rescue_from ActionDispatch::Http::Parameters::ParseError, with: :handle_parse_error
          rescue_from ActiveSupport::MessageVerifier::InvalidSignature, with: :handle_invalid_signature
          rescue_from Spree::RefreshToken::CredentialsChanged, with: :handle_credentials_changed
        end

        protected

        # Main error rendering method with Stripe-style structure
        def render_error(code:, message:, status:, details: nil)
          message = I18n.t('spree.api.errors.request_failed') if message.blank?

          error_response = {
            error: {
              code: code,
              message: message
            }
          }

          error_response[:error][:details] = details if details.present?

          # Another request held the cart for the moment: a retry with the
          # same Idempotency-Key must run again, not read this back.
          detail_code = details[:code] if details.is_a?(Hash)
          if respond_to?(:skip_idempotent_response_storage!, true) &&
             [code, detail_code].any? { |c| Spree::Api::V3::Idempotent::RETRYABLE_ERROR_CODES.include?(c.to_s) }
            skip_idempotent_response_storage!
          end

          render json: error_response, status: status
        end

        # Convenience method for validation errors with ActiveModel::Errors
        def render_validation_error(errors, code: ERROR_CODES[:validation_error])
          details = errors.is_a?(ActiveModel::Errors) ? format_validation_details(errors) : nil
          message = errors.is_a?(ActiveModel::Errors) ? errors.full_messages.to_sentence : errors.to_s

          render_error(
            code: code,
            message: message,
            status: :unprocessable_content,
            details: details
          )
        end

        # Maps symbolic line-item rejections onto the API error-code vocabulary.
        #
        # @param errors [ActiveModel::Errors, Object] structured rejection from a workflow
        # @param default [String] fallback when no recognized symbol is present
        # @return [String] a value from {ERROR_CODES}
        def infer_line_item_error_code(errors, default:)
          return default unless errors.is_a?(ActiveModel::Errors)

          base_symbols = (errors.details[:base] || []).pluck(:error)
          return ERROR_CODES[:price_override_not_allowed] if base_symbols.include?(:price_override_not_allowed)
          return ERROR_CODES[:invalid_price] if base_symbols.include?(:invalid_price)
          return ERROR_CODES[:invalid_quantity] if base_symbols.include?(:quantity_rule_violated)

          default
        end

        # Convenience method for service result errors
        def render_service_error(error, code: ERROR_CODES[:processing_error], status: :unprocessable_content)
          if error.is_a?(Spree::ServiceModule::ResultError) && [Symbol, ActiveModel::Errors].any? { |type| error.value.is_a?(type) }
            error = error.value
          end

          if error.is_a?(Spree::ServiceModule::ResultError) && error.value.is_a?(Hash)
            render_failure_hash(error.value, code: code, status: status)
          elsif error.is_a?(ActiveModel::Errors)
            render_validation_error(error, code: code)
          elsif error.is_a?(String)
            render_error(code: code, message: error, status: status)
          elsif error.is_a?(Symbol)
            # Workflows reject with a symbol naming the reason. Translate it,
            # falling back to the symbol so a missing key is visible rather
            # than silently blank.
            render_error(code: code, message: I18n.t("spree.#{error}", default: error.to_s.humanize), status: status)
          else
            render_error(code: code, message: error.to_s, status: status)
          end
        end

        # A workflow failure that names its reason in a hash (`failure(cart, code:,
        # errors:)`) reads as its messages; printed whole it reached clients as a
        # Ruby hash. The endpoint's own code stays the response code, so clients
        # keyed on it are unaffected, and the hash's reason goes in the details.
        #
        # @param failure [Hash]
        def render_failure_hash(failure, code:, status:)
          failure = failure.to_h.symbolize_keys
          messages = Array(failure[:errors]).filter_map do |entry|
            entry.is_a?(Hash) ? (entry[:message] || entry['message']).presence : entry.to_s.presence
          end

          # A failure naming only its reason reads as that reason, translated
          # the way a bare symbol failure is.
          message = failure[:message].presence || messages.join(', ').presence
          message ||= I18n.t("spree.#{failure[:code]}", default: failure[:code].to_s.humanize) if failure[:code].present?

          render_error(code: code, message: message, status: status, details: failure.except(:message))
        end

        # Renders a failed workflow or service result. A pricing or tax failure
        # the workflow caught itself (so it could roll the cart back) answers as
        # handle_tax_provider_error would have: 503 for an outage, the one
        # status the SDK retries, and 422 for a refusal. Anything else is
        # rendered with +code+.
        #
        # @param result [Spree::ServiceModule::Result]
        # @param code [String] the error code for any other failure
        def render_result_failure(result, code:)
          case result.error.code
          when ERROR_CODES[:tax_provider_unavailable], ERROR_CODES[:provider_unavailable]
            render_error(code: result.error.code, message: result.error.to_s, status: :service_unavailable)
          when ERROR_CODES[:tax_calculation_refused]
            render_error(code: ERROR_CODES[:tax_calculation_refused], message: result.error.to_s, status: :unprocessable_content)
          else
            render_service_error(result.error, code: code)
          end
        end

        # Legacy support - redirect to new error handling
        def render_errors(errors, status = :unprocessable_content)
          code = infer_error_code(errors, status)

          if errors.is_a?(ActiveModel::Errors)
            render_validation_error(errors, code: code)
          else
            message = errors.is_a?(String) ? errors : errors.to_s
            render_error(code: code, message: message, status: status)
          end
        end

        # Exception handlers
        def handle_record_not_found(exception)
          code = determine_not_found_code(exception)
          message = generate_not_found_message(exception)

          render_error(
            code: code,
            message: message,
            status: :not_found
          )
        end

        def handle_sign_in_required(_exception)
          render_error(code: ERROR_CODES[:authentication_required], message: authentication_required_message, status: :unauthorized)
        end

        def handle_access_denied(exception)
          render_error(
            code: ERROR_CODES[:access_denied],
            message: exception.message,
            status: :forbidden,
            details: access_denied_details
          )
        end

        # Names the catalog permission the failed request needed, derived from
        # the controller's `scoped_resource` declaration — the JWT twin of the
        # scope check's `required_scope` (docs/plans/6.0-admin-rbac.md). Only
        # reported when the caller genuinely lacks the key: a denial the caller
        # is capability-authorized for is a record- or store-level condition,
        # and naming a permission they already hold would mislead.
        def access_denied_details
          return unless respond_to?(:scoped_resource_name, true)

          resource = scoped_resource_name
          return unless resource

          required = "#{action_kind}_#{resource}"
          return unless Spree.permissions.key?(required)

          ability = current_ability
          return unless ability.respond_to?(:permission_keys)
          return if ability.permission_keys.include?(required)

          { required_permission: required }
        end

        def handle_gateway_error(exception)
          Rails.error.report(exception, context: error_context, source: 'spree.api.v3')
          render_error(
            code: ERROR_CODES[:gateway_error],
            message: exception.message,
            status: :unprocessable_content,
            details: ({ code: 'payment_in_progress' } if exception.is_a?(Spree::Core::PaymentInProgressError))
          )
        end

        def handle_agent_instrument_not_accepted(exception)
          render_error(code: ERROR_CODES[:agent_instrument_not_accepted], message: exception.message, status: :unprocessable_content)
        end

        # Refused and unavailable are different instructions to the customer, so
        # they keep different codes: one names something to fix, the other is
        # worth retrying. Avalara's own wording is passed through for a refusal
        # because it names the problem better than we can; an outage says only
        # that, since its detail is about our endpoint and belongs in the error
        # tracker.
        def handle_tax_provider_error(exception)
          Rails.error.report(exception, context: error_context, source: 'spree.api.v3')

          refused = exception.is_a?(Spree::Tax::CalculationRefused)
          render_error(
            code: refused ? ERROR_CODES[:tax_calculation_refused] : ERROR_CODES[:tax_provider_unavailable],
            message: refused ? exception.message.to_s : I18n.t('spree.cart_line_item.tax_unavailable'),
            # A refusal is the request's fault, an outage is not. 503 is also
            # the one the SDK retries — it retries on status, not on our code.
            status: refused ? :unprocessable_content : :service_unavailable
          )
        end

        # A missing parameter, a failed validation and an unparseable body are
        # the request's fault, and the response already tells the client what
        # to fix. They are not reported to the error tracker: that is the API
        # working as designed, and reporting it buries real faults under every
        # typo, rejected email or probe. Gateway and tax engine failures are
        # still reported.
        def handle_parameter_missing(exception)
          render_error(
            code: ERROR_CODES[:parameter_missing],
            message: exception.message,
            status: :bad_request
          )
        end

        # Not reported, like a missing parameter.
        def handle_record_invalid(exception)
          render_validation_error(exception.record.errors)
        end

        # Each failing value is keyed by its JSON pointer into the request,
        # e.g. `/preferences/channel_ids/1`.
        def handle_invalid_preferences(exception)
          render_error(
            code: ERROR_CODES[:invalid_preferences],
            message: exception.message,
            status: :unprocessable_content,
            details: exception.failures.group_by { |failure| failure[:pointer] }.transform_values { |failures| failures.pluck(:message) }
          )
        end

        # Not reported: a filter that cannot run is the client's mistake.
        def handle_invalid_filter(exception)
          render_error(
            code: ERROR_CODES[:parameter_invalid],
            message: exception.message,
            status: :unprocessable_content,
            details: { "q[#{exception.filter}]" => [exception.message] }
          )
        end

        # Replacing a has_one on a saved record saves the new one at once, and
        # raises when that one fails its own validations.
        def handle_record_not_saved(exception)
          errors = exception.record&.errors
          return render_validation_error(errors) if errors.present?

          render_error(code: ERROR_CODES[:validation_error], message: exception.message, status: :unprocessable_content)
        end

        def handle_argument_error(exception)
          Rails.error.report(exception, context: error_context, source: 'spree.api.v3')
          render_error(
            code: ERROR_CODES[:invalid_request],
            message: exception.message,
            status: :bad_request
          )
        end

        # A `signed_id` that was tampered with, or has expired (they last a
        # day), is a bad parameter rather than a server fault.
        def handle_credentials_changed(_exception)
          render_error(code: ERROR_CODES[:authentication_failed], message: 'Your password changed while you were signing in. Sign in again.',
                       status: :unauthorized)
        end

        def handle_invalid_signature(_exception)
          render_error(
            code: ERROR_CODES[:parameter_invalid],
            message: I18n.t('spree.upload_reference_invalid'),
            status: :unprocessable_content
          )
        end

        # Not reported: a body that is not valid JSON is the client's mistake.
        def handle_parse_error(exception)
          message = exception.respond_to?(:original_message) ? exception.original_message : exception.message
          render_error(
            code: ERROR_CODES[:invalid_request],
            message: message,
            status: :bad_request
          )
        end


        private

        # Format validation errors for details field
        def format_validation_details(errors)
          errors.messages.to_h do |attribute, messages|
            [wire_error_attribute(errors, attribute), messages.map { |msg| msg }]
          end
        end

        # A setting the API reads and writes under its plain name reports its
        # errors under that name too, never the `preferred_` one the model uses;
        # an attachment slot reports them under the `<slot>_signed_id` it is
        # written with.
        def wire_error_attribute(errors, attribute)
          record_class = errors.objects.first&.base&.class
          (record_class.exposed_preference_name(attribute) if record_class.respond_to?(:exposed_preference_name)) ||
            (record_class.signed_id_attribute_for(attribute) if record_class.respond_to?(:signed_id_attribute_for)) ||
            attribute
        end

        # Infer error code from context
        def infer_error_code(errors, status)
          case status
          when :not_found
            ERROR_CODES[:record_not_found]
          when :forbidden
            ERROR_CODES[:access_denied]
          when :bad_request
            ERROR_CODES[:invalid_request]
          when :unprocessable_content
            errors.is_a?(ActiveModel::Errors) ? ERROR_CODES[:validation_error] : ERROR_CODES[:processing_error]
          else
            ERROR_CODES[:processing_error]
          end
        end

        # Determine specific not found code based on model
        def determine_not_found_code(exception)
          model_name = extract_model_name(exception)

          case model_name
          when 'order'
            request.path.include?('/carts') ? ERROR_CODES[:cart_not_found] : ERROR_CODES[:order_not_found]
          when 'line_item'
            ERROR_CODES[:line_item_not_found]
          when 'variant'
            ERROR_CODES[:variant_not_found]
          else
            ERROR_CODES[:record_not_found]
          end
        end

        # Generate human-readable not found message
        def generate_not_found_message(exception)
          model_name = extract_model_name(exception)

          # Use "Cart" for order models in cart context
          label = if model_name == 'order' && request.path.include?('/carts')
                    'Cart'
                  else
                    model_name&.humanize || 'record'
                  end

          key = raw_id_lookup?(exception) ? 'spree.api.record_not_found_raw_id' : 'spree.api.record_not_found'
          I18n.t(key, model: label)
        end

        # Whether the caller sent a database number where a prefixed ID was
        # expected. Spree's prefixed ID lookups record the value on the error
        # as the caller sent it, a String; Rails' `find` records an Integer
        # when it was decoded from a prefixed ID. Lookups by slug, code or
        # number record nothing, so a numeric slug never gets the hint.
        def raw_id_lookup?(exception)
          exception.id.is_a?(String) && exception.id.match?(/\A\d+\z/)
        end

        # Extract clean model name from exception
        def extract_model_name(exception)
          return nil unless exception.model

          # Remove Spree:: namespace and convert to underscore
          exception.model.to_s.demodulize.underscore
        end

        # Error reporting context
        def error_context
          {
            user_id: current_user&.id,
            store_id: current_store&.id,
            request_id: request.request_id
          }
        end
      end
    end
  end
end
