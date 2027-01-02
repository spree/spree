module Spree
  module Api
    module V3
      module Store
        module Carts
          # Replaces a guest cart's token when the buyer takes the cart over
          # from a checkout link (see Spree::Cart#rotate_token!).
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
                # Completed while this request waited for the lock.
                if @cart.readonly?
                  next render_error(code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:cart_invalid_state],
                                    message: I18n.t('spree.cart_completion_in_progress'), status: :conflict)
                end

                @cart.rotate_token!
                remember_cart_holder(@cart)
                render_cart
              end
            end

            private

            # A retry is answered with the new token, so the answer belongs to
            # the publishable key it was given to: another key holding the old
            # token must not read it.
            def idempotency_partition
              [*super, current_api_key&.id]
            end
          end
        end
      end
    end
  end
end
