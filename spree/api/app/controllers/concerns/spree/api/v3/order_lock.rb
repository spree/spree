require 'English'

module Spree
  module Api
    module V3
      module OrderLock
        extend ActiveSupport::Concern

        included do
          rescue_from ActiveRecord::Deadlocked, with: :handle_order_lock_conflict
          rescue_from ActiveRecord::LockWaitTimeout, with: :handle_order_lock_conflict
        end

        private

        def with_order_lock
          order = @order || @parent || @cart
          holder_was = order.slice(:token, :customer_id) if order.is_a?(Spree::Cart)

          order.with_lock do
            # The lock reloads the row. A cart whose token was replaced, or
            # that an account adopted, since this request was authorized is
            # checked again, so its old holder cannot write.
            authorize_storefront_write!(order, token: cart_token) if holder_was && cart_holder_changed?(order, was: holder_was)

            # Completed carts are readonly — nothing left to version-bump;
            # the row lock alone still serializes the idempotent paths.
            next yield if order.readonly?

            # A completion attempt fixed this cart's totals under the lock and
            # is now off at the gateway — mutating the cart mid-window would
            # complete it with different totals than the ones being charged.
            # The completion claim excludes mutations for exactly that window;
            # checked after acquiring the lock so it cannot race the claim
            # being written. The TTL matches guard_concurrent_completion — a
            # crashed completion must not brick its cart.
            if order.is_a?(Spree::Cart) && order.completion_claimed?
              next render_error(
                code: 'completion_in_progress',
                message: I18n.t('spree.cart_completion_in_progress'),
                status: :conflict
              )
            end

            # Persist increment within the transaction so reloads inside yield see the new version
            @keep_order_lock_version = false
            new_version = order.lock_version + 1
            order.update_column(:lock_version, new_version)

            # A caller's handled exception can already sit in $ERROR_INFO, so
            # only one raised by this operation counts as in flight.
            exception_before = $ERROR_INFO
            begin
              yield
            ensure
              # Operation failed — revert the increment. In an ensure, because
              # a refusal that leaves the action with `return` skips anything
              # after the yield, and the transaction still commits. With an
              # exception in flight the rollback takes the increment with it.
              raised = !$ERROR_INFO.equal?(exception_before)
              refused = performed? && response.status >= 400
              order.update_column(:lock_version, new_version - 1) if !raised && refused && !@keep_order_lock_version
            end
          end
        end

        # For a refusal that still changed something, such as a session the
        # provider had already closed and is now closed here too: the cart's
        # version moves, so a caller watching it sees the change.
        def keep_order_lock_version!
          @keep_order_lock_version = true
        end

        def handle_order_lock_conflict(exception)
          Rails.error.report(exception, context: { order_id: (@order || @parent || @cart)&.id }, source: 'spree.api.v3')
          render_error(
            code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:cart_already_updated],
            message: I18n.t('spree.cart_already_updated'),
            status: :conflict
          )
        end
      end
    end
  end
end
