module Spree
  module Api
    module V3
      # Enforces channel-level storefront access gating on the Store API.
      # The posture is resolved from the request's channel
      # (+Spree::Channel#resolved_storefront_access+, with store fallback):
      #
      # - +login_required+ → 401 on every gated read for unauthenticated requests
      # - +prices_hidden+  → price fields serialized as +null+ for guests
      # - +company_required+ → price fields serialized as +null+ for guests and
      #   for customers who may not buy for an active company
      #
      # "Guest" means no authenticated customer (publishable key or guest cart
      # token without a customer JWT). Only +company_required+ gates a
      # logged-in customer.
      module StorefrontGating
        extend ActiveSupport::Concern

        included do
          before_action :enforce_storefront_login_required!
          before_action :share_price_visibility

          class_attribute :storefront_renders_receipts, instance_writer: false, default: false
        end

        class_methods do
          # Opts a controller out of the +login_required+ gate. Use for endpoints
          # that must stay reachable before authentication — sign in / register,
          # password reset, and what is read before signing in (countries,
          # currencies, locales, markets, policies, sign-up fields, newsletter,
          # tokenized digital downloads).
          #
          # @param conditions [Hash] +if:+ or +unless:+, to opt out for some requests only
          def allow_guest_storefront_access!(**conditions)
            skip_before_action :enforce_storefront_login_required!, raise: false, **conditions
          end

          # Opts a controller out of the +company_required+ price gate. Use
          # for receipt surfaces — completed purchases and the customer's own
          # stored value, money already taken. The posture protects catalog
          # prices, never a buyer's record of what they were charged; the
          # shipped +prices_hidden+ guest semantics stay untouched.
          #
          # For a controller that renders receipts on only some of its paths,
          # call {#rendering_receipt!} on those instead.
          def renders_receipts!
            self.storefront_renders_receipts = true
          end
        end

        protected

        # Declares that this particular response is a receipt, for a
        # controller whose other paths are not — the cart endpoints, which
        # answer with a completed order once checkout has succeeded. Must run
        # before the serializer params are read.
        def rendering_receipt!
          @rendering_receipt = true
          remove_instance_variable(:@pricing_access) if defined?(@pricing_access)
        end

        # Whether this is a guest on a channel that asks visitors to sign in.
        # A controller that opted out of the gate withholds by it what guests
        # may not read there.
        #
        # @return [Boolean]
        def guest_before_required_login?
          try_spree_current_user.blank? && current_channel&.storefront_login_required?
        end

        # @return [Boolean] whether prices must be hidden from this request.
        def hide_prices?
          pricing_access.present?
        end

        # Why prices are withheld from this request — nil when they are
        # visible. Computed once per request; rendered by the serializers
        # beside every nulled price.
        #
        # @return [String, nil]
        def pricing_access
          return @pricing_access if defined?(@pricing_access)

          @pricing_access = compute_pricing_access
        end

        # Injects the price-hiding flag so the shared +price_for+/+price_in+
        # serializer helpers null prices for gated requests, and the reason
        # code the priced payloads render beside the nulls.
        def serializer_params
          super.merge(hide_prices: hide_prices?, pricing_access: pricing_access)
        end

        # Renders a 401 with the shared +authentication_required+ error code.
        # @param message [String] translated error message
        # @param legacy_default [String, nil] deprecated: the two-argument form
        #   (key under +spree.+, fallback text) is removed in Spree 6.3
        def render_authentication_required(message, legacy_default = nil)
          unless legacy_default.nil?
            Spree::Deprecation.warn(
              'render_authentication_required(key, default) is deprecated and will be removed in Spree 6.3. Pass the translated message instead.'
            )
            message = I18n.t("spree.#{message}", default: legacy_default)
          end

          render_error(
            code: ErrorHandler::ERROR_CODES[:authentication_required],
            message: message,
            status: :unauthorized
          )
        end

        private

        # Product search reads it to refuse price filters and sorts.
        def share_price_visibility
          Spree::Current.prices_hidden = hide_prices?
        end

        def compute_pricing_access
          channel = current_channel
          return nil if channel.nil?

          if channel.storefront_prices_hidden?
            'login_required' if try_spree_current_user.blank?
          elsif channel.storefront_company_required? && !receipt_response?
            Spree.company_activation_policy.pricing_access_code(
              user: try_spree_current_user, store: current_store
            )
          end
        end

        # Whether this response is a buyer's record of money already taken,
        # declared for the whole controller or just for this path.
        def receipt_response?
          storefront_renders_receipts || @rendering_receipt.present?
        end

        def enforce_storefront_login_required!
          return unless guest_before_required_login?

          render_authentication_required(I18n.t('spree.api.errors.storefront_login_required'))
        end
      end
    end
  end
end
