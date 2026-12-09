module SpreeAdyen
  module PaymentSources
    class BankTransfer < Base
      # A pending transfer is money the customer has yet to send.
      def holds_funds?
        false
      end
    end
  end
end
