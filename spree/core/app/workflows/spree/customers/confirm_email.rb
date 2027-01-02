module Spree
  module Customers
    # Records that the customer reads mail at their current address. The caller
    # holds the proof: a token that was emailed to +email+, or a sign-in
    # through an identity provider that says it verified +email+.
    #
    # Confirming again changes nothing and publishes nothing.
    class ConfirmEmail < Spree::Workflow
      hooks :after_confirm

      # @param customer [Spree.customer_class]
      # @param email [String] the address the proof is about. Refused when the
      #   customer has another one by now
      def perform(customer:, email:)
        super

        ApplicationRecord.transaction do
          step :lock_customer
          step :ensure_current_email
          step :mark_confirmed
        end
        return success(customer) unless @newly_confirmed

        customer.publish_event('customer.email_confirmed')
        run_hooks :after_confirm
        success(customer)
      end

      private

      def lock_customer
        customer.lock!
      end

      def ensure_current_email
        failure(customer, :email_confirmation_mismatch) unless customer.email.to_s.casecmp?(email.to_s.strip)
      end

      def mark_confirmed
        return if customer.email_confirmed?

        failure(customer) unless customer.update(email_confirmed_at: Time.current)
        @newly_confirmed = true
      end
    end
  end
end
