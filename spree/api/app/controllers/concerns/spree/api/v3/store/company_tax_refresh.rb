module Spree
  module Api
    module V3
      module Store
        # Costs a company's cart again before payment is asked for, under the
        # cart's lock. See Spree::PaymentSessions::RefreshCompanyTax.
        module CompanyTaxRefresh
          private

          # Renders the refusal when the buyer has to see a new total first.
          #
          # @return [Boolean] whether payment can go on
          def company_tax_refreshed?
            result = Spree::PaymentSessions::RefreshCompanyTax.call(cart: @cart)
            return true if result.success?

            reason = result.error.value
            moved = reason.is_a?(Hash) && reason[:code] == 'cart_changed'
            render_result_failure(result, code: Spree::Api::V3::ErrorHandler::ERROR_CODES[moved ? :cart_changed : :processing_error])
            false
          end
        end
      end
    end
  end
end
