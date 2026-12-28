module Spree
  module Api
    module V3
      module Store
        class CartsController < Store::ResourceController
          include Spree::Api::V3::CartResolvable
          include Spree::Api::V3::OrderLock
          # The cart accepts a `po_document_signed_id`.
          include ActiveStorage::SetCurrent

          CHECKOUT_SCOPE = 'dev.ucp.shopping.checkout:manage'.freeze
          accepts_customer_grant 'dev.ucp.shopping.cart:manage', only: %i[index show create update destroy associate]
          accepts_customer_grant CHECKOUT_SCOPE, only: :complete

          skip_before_action :set_resource
          prepend_before_action :require_authentication!, only: [:index, :associate]
          # A full list of discount codes is guessing too: it shares the code
          # endpoint's budget, and each extra code in it costs a request more.
          DISCOUNT_CODE_SCOPE = 'spree/api/v3/store/carts/discount_codes'.freeze
          rate_limit_per_server_key 'discount_code', only: :update, scope: DISCOUNT_CODE_SCOPE,
                                                     unless: -> { params[:discount_codes].nil? }
          before_action :charge_discount_code_guesses, only: :update

          CART_ADDRESS = Spree::Api::V3::RequestSchema.shape('CartAddressParams') do |schema|
            schema.attribute :id, :id,
              description: "An existing address from the buyer's address book, or from the book of the company the cart is for. The other fields are then ignored."
            schema.include_attributes Spree::Api::V3::Store::AddressRequestSchema
          end

          # Creating and updating a cart accept the same fields.
          CART_FIELDS = Spree::Api::V3::RequestSchema.new do |schema|
            schema.attribute :email, :string, format: :email, example: 'customer@example.com'
            schema.attribute :customer_note, :string, example: 'Leave at door'
            schema.attribute :market_id, :id
            schema.attribute :currency, :currency
            schema.attribute :locale, :locale
            schema.attribute :shipping_address_id, :id,
              description: "An existing address to ship to, from the buyer's address book or from the book of the company the cart is for. List both with `GET /store/carts/:id/addresses`.",
              example: 'addr_abc123'
            schema.attribute :billing_address_id, :id,
              description: "An existing address to bill, from the buyer's address book or from the book of the company the cart is for. List both with `GET /store/carts/:id/addresses`.",
              example: 'addr_def456'
            schema.attribute :preferred_stock_location_id, :id
            schema.attribute :company_id, :id, nullable: true, description: <<~TEXT.squish
              The company node this purchase is for. The buyer must have standing over it: a membership
              on that node or one of its ancestors. Null clears it, and with it the company's catalog,
              pricing and tax anchoring.
            TEXT
            schema.attribute :po_number, :string, nullable: true, description: <<~TEXT.squish
              The buyer's own purchase-order reference. Their accounting reconciles the order, the
              invoice and the payment against it. Blank clears it.
            TEXT
            schema.attribute :po_document_signed_id, :string, nullable: true, description: <<~TEXT.squish
              The `signed_id` of the buyer's purchase order, from `POST /store/carts/:id/po_document`.
              Blank detaches the document.
            TEXT
            schema.attribute :use_shipping, :boolean,
              description: 'When true, copies the shipping address to the billing address.'
            schema.attribute :shipping_address, :object, shape: CART_ADDRESS, description: 'A new shipping address.'
            schema.attribute :billing_address, :object, shape: CART_ADDRESS, description: 'A new billing address.'
            schema.attribute :metadata, :hash,
              description: 'Write-only key-value metadata, merged with what the cart has.'
            schema.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
              Values for the order fields shoppers fill in, listed by `GET /store/custom_field_definitions?q[resource_type_eq]=order`.
              Each is checked against its field's rules; an unknown key is refused. Fields not named keep their values.
              The values move to the order when checkout completes.
            TEXT
            schema.attribute :items, :array,
              as: 'LineItemInputParams',
              description: 'Items to upsert: sets the quantity of a variant already in the cart, adds the others.' do |item|
              item.attribute :variant_id, :id, required: true, example: 'variant_abc123'
              item.attribute :quantity, :integer, example: 2, description: 'Defaults to 1.'
              item.attribute :metadata, :hash, description: 'Key-value metadata, merged with what the line item has.'
              item.attribute :options, :hash
              item.attribute :custom_fields, :array, of: Spree::Api::V3::Store::CustomFieldValueRequestSchema, description: <<~TEXT.squish
                Values for the fields customers fill in when buying this product, listed on the product with
                `expand=line_item_fields`. The item sets the quantity of the variant's line holding the same values,
                or adds a line of its own. A key the product does not take is refused.
              TEXT
            end
          end

          request_params('CreateCartParams', action: :create) { |body| body.include_attributes CART_FIELDS }
          request_params('UpdateCartParams', action: :update) do |body|
            body.include_attributes CART_FIELDS
            body.attribute :replace_items, :boolean, description: <<~TEXT.squish
              When true, `items` is the whole cart: every line it does not list is removed, and an empty
              list empties the cart. Requires `items`. When false or absent, `items` only adds lines and
              changes quantities.
            TEXT
            body.attribute :discount_codes, :array, of: :string, example: ['SAVE10'], description: <<~TEXT.squish
              The full list of discount codes the cart should hold. A code the cart holds that is not listed
              is taken off, and a listed code is applied. A code the store refuses is reported in `warnings`
              with the code under `discount_code`; the rest still apply.
            TEXT
            body.attribute :fulfillments, :array, description: <<~TEXT.squish do |fulfillment|
              Delivery choices, saved together: each fulfillment of the cart with the delivery rate to select.
              Fulfillments not listed keep their rate. Changing the items or the address in the same request
              gives fulfillments new ids; the choice is kept unless the cart now ships to another address.
              A fulfillment or rate the cart no longer has refuses the whole request.
            TEXT
              fulfillment.attribute :id, :id, required: true, example: 'ful_abc123'
              fulfillment.attribute :selected_delivery_rate_id, :id, required: true, example: 'dr_abc123'
            end
          end

          # GET /api/v3/store/carts/:id
          # Returns cart by prefixed ID
          # Auto-advances the checkout state machine so that shipments and
          # payment requirements are up-to-date (temporary until Spree 6 removes
          # the state machine).
          def show
            @cart = find_cart

            # Never under a live completion claim — the advance mutates under
            # with_order_lock, and a read must not 409 against the fence.
            unless @cart.completion_claimed?
              if @cart.ship_address_id.present? && @cart.fulfillments.empty?
                ActiveRecord::Base.connected_to(role: :writing) do
                  with_order_lock { Spree.checkout_advance_service.call(order: @cart) }
                end
              elsif @cart.delivery_rates_stale?
                # A delivery method changed since the options were quoted.
                ActiveRecord::Base.connected_to(role: :writing) do
                  with_order_lock { @cart.refresh_stale_delivery_rates! }
                end
              end
            end
            # A completion claimed the cart between the check above and the lock.
            return if performed?

            # The customer is returning to a cart that may have sat for days.
            sweep_unbuyable_lines!
            sweep_unavailable_coupon_code!
            render_cart
          end

          # POST /api/v3/store/carts
          # Creates a new shopping cart (order)
          # Can be created by guests or authenticated customers
          def create
            result = Spree.carts_create_service.call(
              params: permitted_params.merge(
                customer: current_user,
                store: current_store,
                channel: current_channel,
                currency: current_currency,
                locale: current_locale,
                agent: agent_attributes,
                **default_address_options
              )
            )

            if result.success?
              @cart = result.value
              render_cart(status: :created)
            else
              # A refused field is a validation error, as it is on update.
              invalid = result.error.value.is_a?(ActiveModel::Errors)
              render_result_failure(result, code: ERROR_CODES[invalid ? :validation_error : :processing_error])
            end
          end

          # PATCH /api/v3/store/carts/:id
          # Updates cart info (email, addresses, special instructions).
          # Auto-advances to the next checkout step when possible.
          def update
            find_cart!
            authorize_address_book_access!

            with_order_lock do
              result = Spree.carts_update_service.call(
                cart: @cart,
                params: permitted_params.merge(default_address_options)
              )

              if result.success?
                sweep_unavailable_coupon_code!
                render_cart
              else
                render_result_failure(result, code: ERROR_CODES[:validation_error])
              end
            end
          end

          # Abandons a cart after checking its completion claim under the row lock.
          #
          # @return [void]
          def destroy
            find_cart!

            with_order_lock do
              result = Spree.cart_destroy_service.call(cart: @cart)

              if result.success?
                head :no_content
              else
                render_service_error(result.error.to_s)
              end
            end
          end

          # PATCH /api/v3/store/carts/:id/associate
          # Associates a guest cart with the currently authenticated user.
          # Requires: JWT authentication + cart ID in URL + possession of the
          # cart's token (x-spree-token). The token is the credential that
          # authorizes claiming the cart, so it is required even when the cart
          # is already the caller's own.
          def associate
            @cart = find_cart_for_association
            authorize_storefront_write!(@cart, token: cart_token)
            require_cart_token!

            result = Spree.cart_associate_service.call(guest_cart: @cart, customer: current_user, guest_only: true, **default_address_options)

            if result.success?
              # Signing in hands back a cart built earlier, possibly long ago.
              sweep_unbuyable_lines!
              sweep_unavailable_coupon_code!
              render_cart
            else
              render_service_error(result.error.to_s)
            end
          end

          # POST /api/v3/store/carts/:id/complete
          # Completes the checkout — returns Order (not Cart).
          # Idempotent: if the cart is already completed, falls back to the
          # orders scope and returns the completed order.
          def complete
            find_cart!(include_completed: true)

            if @cart.guest_checkout_disallowed?
              return render_authentication_required(I18n.t('spree.api.errors.guest_checkout_not_allowed'))
            end

            result = Spree::Dependencies.carts_complete_workflow.constantize.call(cart: @cart)

            if result.success?
              @cart = result.value
              render_order
            elsif payment_returned?(result)
              render_error(code: ERROR_CODES[:payment_returned], message: I18n.t('spree.payment_returned'), status: :unprocessable_content)
            elsif result.error.to_s.present?
              render_result_failure(result, code: ERROR_CODES[:cart_cannot_complete])
            else
              render_service_error('Could not complete checkout', code: ERROR_CODES[:cart_cannot_complete])
            end
          rescue ActiveRecord::RecordNotFound
            # An application that may check out but not read orders names its cart.
            raise unless customer_grant_allows?('dev.ucp.shopping.order:read')

            # Gateway-race retry with the id the client got back: the webhook
            # completed the cart and the client re-posts. Foreign prefixes never
            # decode against carts, so this only fires for an order or group id
            # (or a genuinely unknown one, which 404s below). A split checkout
            # handed the client a group, so both have to resolve here.
            @cart = find_completed_result!
            authorize_storefront_read!(@cart, token: cart_token)

            render_order
          end

          protected

          # Delivery choices and saved addresses belong to checkout, so an
          # application that sends them with a cart needs that scope as well.
          def required_customer_scopes
            scopes = super
            scopes |= [CHECKOUT_SCOPE] if action_name.in?(%w[create update]) && checkout_params_sent?
            scopes
          end

          # A paid cart that no retry can complete gets its money back now,
          # while the buyer is here to pay again, rather than when the
          # gateway's webhook arrives.
          #
          # @return [Boolean] whether any payment is being returned
          def payment_returned?(result)
            failure = Spree::Carts::CompletionFailure.new(result)
            return false unless failure.blocked?

            @cart.payment_sessions_holding_money.map do |payment_session|
              Spree.payment_session_return_payment_workflow.call(
                payment_session: payment_session,
                reason: "its cart cannot be completed (#{failure.code})"
              )
            end.any?(&:success?)
          end

          # The completed result behind an id the client is retrying with —
          # either the single order a plain checkout produced, or the group a
          # split one did.
          #
          # @return [Spree::Order, Spree::OrderGroup]
          def find_completed_result!
            current_store.orders.complete.find_by_prefix_id!(params[:id])
          rescue ActiveRecord::RecordNotFound
            current_store.order_groups.find_by_prefix_id!(params[:id])
          end

          def model_class
            Spree::Cart
          end

          def serializer_class
            Spree.api.cart_serializer
          end

          # Channel-scoped: a storefront surface lists only its own channel's
          # carts — without this, a blended DTC + wholesale storefront leaks
          # the user's wholesale cart into the DTC surface (and vice versa).
          # Explicit by-ID lookups (show/update) stay cross-channel so a shared
          # checkout can load any cart the caller is authorized for.
          def scope
            storefront_access_policy.
              scope(current_store.carts.incomplete.where(channel: current_channel)).
              order(updated_at: :desc)
          end

          private

          # The agent behind a new cart, from the headers `@spree/mcp` sets. Read
          # only from a server-side key, as X-Spree-Buyer-IP is: anyone else
          # could name any agent, and the profile address decides where its
          # order updates go.
          def agent_attributes
            return {} unless server_side_key_request?

            Spree::Cart.agent_attributes_from(
              user_agent: request.headers['X-Spree-Agent-User-Agent'],
              profile_url: request.headers['X-Spree-Agent-Profile-Url'],
              verified: request.headers['X-Spree-Agent-Verified']
            )
          end

          # Every code in the list is a guess at a promotion, so each one past
          # the first counts as a request, in the caller's API-wide budget and
          # in the per-key budget the discount code endpoint keeps.
          def charge_discount_code_guesses
            codes = params[:discount_codes]
            return unless codes.is_a?(Array)

            extra = codes.map { |code| code.to_s.strip.downcase }.compact_blank.uniq.first(Spree::Carts::Update::MAX_DISCOUNT_CODES).size - 1
            return unless extra.positive?

            over = charge_rate_limit(['rate-limit', RateLimitHeaders::RATE_LIMIT_SCOPE, rate_limit_bucket], extra, rate_limit_ceiling)
            if buyer_named_request?
              key = ['rate-limit', DISCOUNT_CODE_SCOPE, 'discount_code-server-key', publishable_api_key.id]
              over = charge_rate_limit(key, extra, Spree::Api::Config[:rate_limit_per_key]) || over
            end
            render_rate_limited if over
          end

          # @return [Boolean] whether the bucket is now past its limit
          def charge_rate_limit(key, amount, limit)
            Rails.cache.increment(key.join(':'), amount, expires_in: Spree::Api::Config[:rate_limit_window].seconds).to_i > limit
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          # Find incomplete cart for associate action.
          # Only finds guest carts (no user) or carts already owned by current user (idempotent).
          ADDRESS_BOOK_PARAMS = %i[shipping_address billing_address shipping_address_id billing_address_id].freeze

          # A typed address on a customer's cart is saved into that customer's
          # address book and may become their default, and an address id names
          # an entry of that book. The guest token proves the caller holds the
          # cart, not the account, so those writes need the owner.
          def authorize_address_book_access!
            return if @cart.customer.nil?
            return unless ADDRESS_BOOK_PARAMS.any? { |key| params.key?(key) }

            authorize_storefront_write!(@cart, token: nil)
          end

          # A cart is filled with the customer's default addresses, and its
          # answer shows them, so only an application that may read the
          # customer's addresses gets that.
          def default_address_options
            customer_grant_allows?(CHECKOUT_SCOPE) ? {} : { assign_default_addresses: false }
          end

          def checkout_params_sent?
            return true if %i[fulfillments preferred_stock_location_id shipping_address_id billing_address_id].any? { |key| params.key?(key) }

            %i[shipping_address billing_address].any? do |key|
              address = params[key]
              address.respond_to?(:key?) && address.key?(:id)
            end
          end

          def find_cart_for_association
            current_store.carts.incomplete.where(customer: [nil, current_user]).find_by_prefix_id!(params[:id])
          end
        end
      end
    end
  end
end
