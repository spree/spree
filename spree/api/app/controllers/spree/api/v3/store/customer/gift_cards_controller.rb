module Spree
  module Api
    module V3
      module Store
        module Customer
          class GiftCardsController < ResourceController
            prepend_before_action :require_authentication!

            # The customer's own balances are a receipt surface.
            renders_receipts!

            protected

            def set_parent
              @parent = current_user
            end

            def model_class
              Spree::GiftCard
            end

            def serializer_class
              Spree.api.gift_card_serializer
            end

            def scope
              super.order(created_at: :desc)
            end
          end
        end
      end
    end
  end
end
