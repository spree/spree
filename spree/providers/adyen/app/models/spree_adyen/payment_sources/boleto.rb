module SpreeAdyen
  module PaymentSources
    class Boleto < Base
      # A pending voucher is money the customer has yet to pay.
      def holds_funds?
        false
      end
    end
  end
end
