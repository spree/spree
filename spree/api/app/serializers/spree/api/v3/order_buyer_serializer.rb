module Spree
  module Api
    module V3
      # The customer behind an order, as their company colleagues see them:
      # enough to say whose order it is, and nothing else of their account.
      class OrderBuyerSerializer < BaseSerializer
        typelize full_name: [:string, nullable: true, comment: "The buyer's name. Null when their account has none."]

        attribute(:full_name) { |customer| customer.full_name.presence }
      end
    end
  end
end
