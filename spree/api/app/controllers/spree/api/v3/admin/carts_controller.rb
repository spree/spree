module Spree
  module Api
    module V3
      module Admin
        # Carts that never became an order, active and abandoned, read-only.
        # A completed cart is reached through its order (`expand=cart`), so it
        # is not listed here and answers 404.
        class CartsController < ResourceController
          scoped_resource :orders

          protected

          def model_class
            Spree::Cart
          end

          # The list is a summary; one cart is the full record a detail page
          # needs, which an order's `expand=cart` returns too.
          def serializer_class
            action_name == 'show' ? Spree.api.admin_cart_serializer : Spree.api.admin_cart_summary_serializer
          end

          def scope
            super.incomplete
          end

          def collection_includes
            [:customer, :bill_address, :ship_address]
          end
        end
      end
    end
  end
end
