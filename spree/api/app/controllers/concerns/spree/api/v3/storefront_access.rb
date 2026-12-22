module Spree
  module Api
    module V3
      # Storefront access checks backed by Spree::Storefront::AccessPolicy —
      # the Store API's replacement for CanCanCan. Ownership scoping remains
      # the primary enforcement; these helpers cover the checks a scope cannot
      # express (guest-token access to a specific cart or order).
      module StorefrontAccess
        extend ActiveSupport::Concern

        protected

        def storefront_access_policy
          @storefront_access_policy ||= Spree.storefront_access_policy_class.new(
            user: current_user,
            store: current_store
          )
        end

        # Serializers read the caller's company permissions through the policy.
        def serializer_params
          super.merge(storefront_access_policy: storefront_access_policy)
        end

        # @raise [Spree::Storefront::AccessDenied] when the caller can neither
        #   prove ownership nor (for carts/orders) present the guest token
        def authorize_storefront_read!(record, token: nil)
          return remember_cart_holder(record) if storefront_access_policy.readable?(record, token: token)

          deny_storefront_access!(record, token)
        end

        # @raise [Spree::Storefront::AccessDenied] when unreadable — or, for
        #   carts and orders, already completed
        def authorize_storefront_write!(record, token: nil)
          return remember_cart_holder(record) if storefront_access_policy.writable?(record, token: token)

          deny_storefront_access!(record, token)
        end

        # The token and owner a cart had when this request was let in. A cart
        # reloaded later may carry a token the buyer replaced it with since,
        # which the request must not be handed unless it passes again.
        def remember_cart_holder(record)
          @cart_holder = record.slice(:token, :customer_id) if record.is_a?(Spree::Cart)
          nil
        end

        # @return [Boolean] whether the cart's token or owner differs from when
        #   this request was let in (or from the cart in hand, when it never was)
        def cart_holder_changed?(cart, was: nil)
          cart.slice(:token, :customer_id) != (@cart_holder || was)
        end

        private

        def deny_storefront_access!(record, token)
          raise Spree::Storefront::SignInRequired if storefront_access_policy.sign_in_required?(record, token: token)

          raise Spree::Storefront::AccessDenied
        end
      end
    end
  end
end
