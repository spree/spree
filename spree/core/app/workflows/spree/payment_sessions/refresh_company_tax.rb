module Spree
  module PaymentSessions
    # Costs a company's cart again before payment is asked for. A member or
    # staff can change the company's tax number while a colleague's cart is
    # open, and nothing else re-costs that cart. When the total moves, payment
    # is refused once, so nobody pays a total they have not seen.
    #
    # Called under the cart's lock.
    class RefreshCompanyTax < Spree::Workflow
      # @param cart [Spree::Cart]
      def perform(cart:)
        super
        halt!(cart) if cart.company_legal_entity.nil?

        step :recalculate
        success(cart)
      end

      private

      def recalculate
        total_before = cart.total
        recalculated = cart.recalculate_totals!
        return recalculated if recalculated.failure?
        return if cart.total == total_before

        failure(cart, code: 'cart_changed', message: I18n.t('spree.cart_total_changed'), current_total: cart.total)
      end
    end
  end
end
