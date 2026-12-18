module Spree
  module Api
    module V3
      module Store
        module Carts
          # Replaces a guest cart's token. A cart token is a bearer credential:
          # whoever built the cart (a shopping agent, or anyone who sent the
          # buyer a link to it) still holds it after the buyer takes the cart
          # over. The storefront calls this when the buyer continues from a
          # checkout link, so the link stops working and only the buyer's
          # browser keeps the cart.
          class TokensController < Store::BaseController
            include Spree::Api::V3::CartResolvable
            include Spree::Api::V3::OrderLock

            before_action :find_cart!

            # PATCH /api/v3/store/carts/:cart_id/token
            def update
              # Checked under the row lock, so two requests holding the same
              # token cannot both rotate it and each believe theirs won. A cart
              # being completed is refused: the orders it is becoming would
              # keep the old token.
              with_order_lock do
                require_cart_token!
                @cart.rotate_token!
                render_cart
              end
            end

            private

            # Only the holder of the current token may replace it: a signed-in
            # owner reaching the cart by session has no link to revoke.
            def require_cart_token!
              valid = cart_token.present? && ActiveSupport::SecurityUtils.secure_compare(cart_token, @cart.token.to_s)

              raise Spree::Storefront::AccessDenied unless valid
            end
          end
        end
      end
    end
  end
end
