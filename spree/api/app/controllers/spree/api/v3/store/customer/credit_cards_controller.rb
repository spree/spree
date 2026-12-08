module Spree
  module Api
    module V3
      module Store
        module Customer
          class CreditCardsController < ResourceController
            prepend_before_action :require_authentication!

            protected

            def set_parent
              @parent = current_user
            end

            # A saved card belongs to the store-scoped payment method it was
            # created against. A customer moved from a multi-store install may
            # hold cards of another store's methods, so only this store's show.
            def scope
              @parent.credit_cards.where(payment_method_id: current_store.payment_methods.select(:id))
            end

            def model_class
              Spree::CreditCard
            end

            def serializer_class
              Spree.api.credit_card_serializer
            end
          end
        end
      end
    end
  end
end
