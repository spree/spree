module Spree
  module Payments
    # Cancels the payment sessions an order was placed without, so none of
    # them can still be paid. The cursor is the last session handled. A
    # refusal is handled: asking again cannot change it. A session the
    # provider could not be reached about is not, so a later run asks
    # again. The buyer already holds that session's client secret.
    class CancelUnusedSessionsJob < Spree::BaseJob
      include ActiveJob::Continuable

      # Continuable resumes only after a cursor is saved. The first session
      # has none, so an outage there would drop the job and leave the intent
      # payable. A refusal never reaches this retry: #cancel reports it.
      retry_on StandardError, wait: :polynomially_longer, attempts: 5
      # Must come after `retry_on StandardError` so DeserializationError lands in discard.
      discard_on ActiveJob::DeserializationError

      # Placement can run inside a webhook's transaction; enqueued before it
      # commits, the job could read the order before its sessions moved onto it.
      self.enqueue_after_transaction_commit = true

      # @param order_id [Integer, nil] a placed order: cancels every unused session
      # @param cart_id [Integer, nil] a cart whose currency changed: cancels the
      #   unused sessions opened in another currency, which can no longer pay it
      def perform(order_id = nil, cart_id: nil)
        # Outside the step on purpose: runs on every execution, resumes included.
        @owner = cart_id ? Spree::Cart.find_by(id: cart_id) : Spree::Order.find_by(id: order_id)
        return if @owner.nil?

        Spree::Current.store = @owner.store

        step :cancel_sessions
      end

      private

      def unused_sessions
        sessions = @owner.payment_sessions.unused
        @owner.is_a?(Spree::Cart) ? sessions.in_other_currency_than(@owner.currency) : sessions
      end

      def cancel_sessions(step)
        payment_sessions = unused_sessions.order(:id)
        payment_sessions = payment_sessions.where(Spree::PaymentSession.arel_table[:id].gt(step.cursor)) if step.cursor

        payment_sessions.each do |payment_session|
          cancel(payment_session)
          step.set!(payment_session.id)
        end
      end

      def cancel(payment_session)
        payment_session.payment_method.cancel_payment_session(payment_session: payment_session)
      rescue Spree::Core::GatewayError => error
        # An unknown outcome is not a refusal. Cancel can be asked again;
        # counting it handled leaves the intent payable.
        raise if error.is_a?(Spree::Core::AmbiguousGatewayError)

        # A refusal means the session was paid after all; retrying
        # cannot change that, and the order is placed either way.
        Rails.error.report(
          error,
          context: { payment_session_id: payment_session.id, @owner.model_name.element.foreign_key => @owner.id },
          source: 'spree.payments.cancel_unused_sessions'
        )
      end
    end
  end
end
