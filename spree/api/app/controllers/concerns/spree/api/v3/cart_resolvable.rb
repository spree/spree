module Spree
  module Api
    module V3
      module CartResolvable
        extend ActiveSupport::Concern

        include Spree::Api::V3::PurchaseSerialization

        protected

        # Find cart by prefixed ID and authorize read access (owner or guest
        # token). Completed carts are not carts anymore — they 404 unless the
        # caller opts in (idempotent completion, payment-session confirm races).
        #
        # Pass +token: nil+ to demand ownership. A guest token proves the
        # caller holds this cart, which is the right bar for the cart's own
        # contents and no higher — an endpoint reaching past the cart into
        # something the account holds asks for the account instead.
        #
        # @return [Spree::Cart]
        def find_cart(include_completed: false, token: cart_token)
          @cart = resolve_cart(include_completed: include_completed)
          authorize_storefront_read!(@cart, token: token)
          @cart
        end

        # Find the cart and authorize it for mutation. A completed cart
        # resolves only for opted-in flows, where mutation is impossible — a
        # read check is the right bar there.
        # @return [Spree::Cart]
        def find_cart!(include_completed: false)
          @cart = resolve_cart(include_completed: include_completed)

          if @cart.completed?
            authorize_storefront_read!(@cart, token: cart_token)
          else
            authorize_storefront_write!(@cart, token: cart_token)
          end

          @cart
        end

        # Demands the customer a cart belongs to, for an action that reaches
        # past the cart into their account. A guest's cart has no account
        # behind it, so its token stays enough. Read from the column: a cart
        # whose customer was deleted still names their company, and must not
        # fall back to the token.
        #
        # A caller with no JWT is told to sign in (401), so a storefront whose
        # JWT expired mid-checkout refreshes it; another customer is refused.
        #
        # @return [Boolean] false when a response was rendered
        def authorize_cart_owner!
          return true if @cart.customer_id.nil?
          return false unless require_authentication!

          authorize_storefront_read!(@cart, token: nil)
          true
        end

        # Demands the cart's token, even from a caller who owns the cart: the
        # token, not ownership, is what claims or replaces it.
        def require_cart_token!
          valid = cart_token.present? && @cart.token.present? && ActiveSupport::SecurityUtils.secure_compare(cart_token, @cart.token)

          raise Spree::Storefront::AccessDenied unless valid
        end

        def resolve_cart(include_completed:)
          cart_id = params[:cart_id] || params[:id]
          scope = current_store.carts
          scope = scope.incomplete unless include_completed
          scope.find_by_prefix_id!(cart_id)
        end

        # Render the cart as JSON using the cart serializer. Rendering never
        # mutates: an action that wants unbuyable lines swept calls
        # +sweep_unbuyable_lines!+ itself first.
        #
        # Serialized from a fresh, lazily preloading read, since lazy
        # preloading does not reach lines and fulfillments a write built. The
        # warnings exist only in memory, so they are carried over.
        def render_cart(status: :ok)
          cart = current_store.carts.where(id: @cart.id).preload_associations_lazily.take!
          # A cart whose token was replaced, or that an account adopted, since
          # this request was authorized is not handed to its old holder.
          authorize_storefront_read!(cart, token: cart_token) if cart_holder_changed?(cart, was: @cart.slice(:token, :customer_id))
          cart.warnings = @cart.warnings

          hash = Spree.api.cart_serializer.new(cart, params: serializer_params).to_h
          # A field selection never hides the guest's cart token, nor the one-time
          # warnings about lines this request removed.
          render json: filter_fields(hash, keep: %w[token warnings]), status: status
        end

        # Drops lines the customer can no longer buy — a discontinued product,
        # or stock that ran out while the cart sat idle. For reads of a cart
        # the customer is returning to, never for the write that just
        # happened: an add a stock check already approved must not be
        # second-guessed in the same request, and an external inventory
        # provider makes that contradiction routine, since the provider
        # answers the write while the sweep reads Spree's own rows.
        def sweep_unbuyable_lines!
          @cart = @cart.remove_out_of_stock_items!
        end

        # Drops a batch coupon code the cart no longer holds. Unlike the line
        # sweep this runs after writes too, since an API client may rely on
        # write responses alone to learn why its discount went.
        def sweep_unavailable_coupon_code!
          @cart = @cart.remove_unavailable_coupon_code!
        end

        # Render what the checkout produced (for the complete action).
        #
        # A checkout spanning several sellers produced a group of orders rather
        # than one order, and the group is what the customer bought — so it is
        # what comes back, with the per-seller orders nested inside it. A
        # storefront that knows nothing about groups still finds every order it
        # needs there.
        def render_order(status: :ok)
          # What comes back is a completed purchase, so it is a receipt even
          # though the cart endpoints are not a receipt surface as a whole: a
          # buyer who lost their standing after paying still gets the totals
          # they were charged.
          rendering_receipt!

          # Read back through a lazily preloading relation rather than
          # reloaded in place: a group's orders, and everything each of them
          # renders, then load once for all of them instead of once per order.
          purchases = @cart.is_a?(Spree::OrderGroup) ? current_store.order_groups : current_store.orders
          # Chained through `where` first: an association collection drops the
          # lazy flag when `find` rebuilds the query from the association.
          record = purchases.where(id: @cart.id).preload_associations_lazily.take!

          render json: purchase_serializer_for(record).new(record, params: serializer_params).to_h, status: status
        end

        # Return the cart token from the request headers.
        # @return [String, nil]
        def cart_token
          request.headers['x-spree-token']
        end
      end
    end
  end
end
