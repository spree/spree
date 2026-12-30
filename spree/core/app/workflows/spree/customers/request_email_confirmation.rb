module Spree
  module Customers
    # Asks for the email that lets a customer confirm their address, when the
    # store requires it before they sign in or before a company they registered
    # may trade. Anyone else gets nothing.
    class RequestEmailConfirmation < Spree::Workflow
      EVENT = 'customer.email_confirmation_requested'.freeze

      # @param customer [Spree.customer_class]
      # @param store [Spree::Store]
      def perform(customer:, store:)
        super

        step :skip_unless_needed
        step :publish_request
        success(customer)
      end

      private

      def skip_unless_needed
        return if customer.email_confirmation_required?

        halt!(customer) if customer.registered_companies.where(store_id: store.id).none?(&:awaiting_email_confirmation?)
      end

      # A credential event: it reaches only webhook endpoints that name it, and
      # the token stays out of the delivery log.
      def publish_request
        customer.publish_event(
          EVENT,
          customer.event_payload_for(EVENT, confirmation_token: customer.generate_token_for(:email_confirmation), store: store)
        )
      end
    end
  end
end
