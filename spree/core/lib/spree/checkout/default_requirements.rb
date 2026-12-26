module Spree
  module Checkout
    # Built-in checkout requirements that map to the standard Spree checkout flow.
    #
    # Checks line items, email, shipping address, shipping method, and payment
    # against the cart — checkout is a cart-phase concern. The heavier
    # completion-only checks (per-item stock, discontinued products, guest
    # policy) run only when +completion: true+ is passed, so the advisory
    # requirements feed on cart reads stays cheap.
    #
    # @see Requirements
    class DefaultRequirements
      # Everything the discontinuation and stock checks read, so a set of
      # lines is checked at once.
      STOCK_CHECK_ASSOCIATIONS = {
        variant: [{ product: %i[store product_publications] }, { stock_levels: %i[stock_location active_stock_reservations] }]
      }.freeze

      # Everything the line item field check reads, so a cart's lines are checked at once.
      LINE_ITEM_FIELD_ASSOCIATIONS = [
        :custom_fields,
        { variant: { product: { product_type: { product_type_custom_field_definitions: :custom_field_definition } } } }
      ].freeze

      # @param cart [Spree::Cart]
      def initialize(cart)
        @cart = cart
      end

      # @param completion [Boolean] include the completion-only checks
      # @return [Array<Hash{Symbol => String}>] unmet requirements as
      #   +{ step:, field:, code:, message: }+ hashes; one about a single line
      #   also names it as +line_item_id+
      def call(completion: false)
        requirements = advisory_requirements
        return requirements unless completion

        requirements + completion_requirements
      end

      private

      def advisory_requirements
        [].tap do |r|
          r << req('cart', 'line_items', I18n.t('spree.checkout_requirements.line_items_required')) unless @cart.line_items.any?
          r << req('address', 'email', I18n.t('spree.checkout_requirements.email_required')) unless @cart.email.present?
          r << req('address', 'ship_address', I18n.t('spree.checkout_requirements.ship_address_required')) if @cart.shipping_address_required? && @cart.ship_address.blank?
          r << ship_address_outside_market_requirement unless @cart.market_serves_address?(@cart.ship_address)
          r << req('delivery', 'delivery_method', I18n.t('spree.checkout_requirements.delivery_method_required')) if delivery_step_required? && !delivery_method_selected?
          r.concat(undeliverable_errors)
          r.concat(market_exclusion_errors)
          r << req('payment', 'payment', I18n.t('spree.checkout_requirements.payment_required')) if payment_required? && !payment_satisfied?
          r << gift_card_paid_with_balance_requirement if gift_card_paid_with_balance?
          r << req('address', 'po_number', I18n.t('spree.checkout_requirements.po_number_required')) if po_number_missing?
          r << company_unavailable_requirement if @cart.company_standing_lost?
          r.concat(missing_custom_field_requirements)
          r.concat(missing_line_item_custom_field_requirements)
          r << order_minimum_requirement if below_order_minimum?
        end
      end

      def completion_requirements
        errors = stock_errors + quantity_rule_errors + assortment_errors + payment_rule_errors
        errors << req('address', 'email', I18n.t('spree.guest_checkout_not_allowed'), code: 'guest_checkout_not_allowed') if @cart.guest_checkout_disallowed?
        errors << company_requirement if company_requirement_unmet?
        errors
      end

      # Signed-in buyers only: a guest's remedy is signing in, which
      # guest_checkout_not_allowed already says. A buyer who lost the company
      # their cart names is told so by company_unavailable.
      def company_requirement_unmet?
        return false if @cart.customer.nil? || keyed_in_by_staff? || @cart.company_standing_lost?

        @cart.company_activation_missing?
      end

      # Two remedies, two codes: a buyer who may buy for an active company
      # (the same test that shows them prices) only has to say which one the
      # order is for, while everyone else has to register or join one, or
      # wait for activation.
      def company_requirement
        access_code = Spree.company_activation_policy.
                      pricing_access_code(user: @cart.customer, store: @cart.store)
        code = access_code.nil? ? 'company_selection_required' : 'company_activation_required'

        req('address', 'company', I18n.t("spree.checkout_requirements.#{code}"), code: code)
      end

      # Re-checked at completion because an agreement can change between the
      # add and the checkout — a company moved to a different tier, a term
      # edited. Naming the nearest valid quantities rather than rounding: a
      # silent adjustment on a wholesale order is a five-figure surprise.
      def quantity_rule_errors
        @cart.quantity_rule_violations.map do |_line_item, message|
          req('cart', 'line_items', message, code: 'quantity_rule_violated')
        end
      end

      # Re-checked at completion because a line can outlive the add that
      # admitted it: a guest cart claimed after sign-in, a cart moved to
      # another company, an assortment edited since. An order arriving here is
      # staff's draft, which may sell outside the buyer's catalogs. A
      # discontinued line already has its own requirement.
      def assortment_errors
        return [] unless @cart.is_a?(Spree::Cart)

        line_items = completion_line_items.reject do |line_item|
          discontinued?(line_item) || market_excluded_line_items.include?(line_item)
        end
        orderable_ids = @cart.orderable_variants.where(id: line_items.map(&:variant_id)).pluck(:id).to_set

        line_items.reject { |line_item| orderable_ids.include?(line_item.variant_id) }.map do |line_item|
          req('cart', 'line_items', I18n.t('spree.cart_line_item.not_orderable', li_name: line_item.name), code: 'not_orderable')
        end
      end

      # Carts::Update refuses a new address outside the market, but a cart can
      # come to hold one without anyone writing it: the merchant took the
      # country out of the market, or the address was set before the rule.
      def ship_address_outside_market_requirement
        req('address', 'ship_address', @cart.ship_address_outside_market_message, code: 'ship_address_outside_market')
      end

      # Advisory, so a buyer whose market changed with their country reads it
      # while they can still switch back or remove the line; the line is kept
      # rather than dropped, since switching back makes it sellable again.
      # Staff orders are held to it too: an exclusion is a distribution right,
      # not a commercial term (docs/plans/6.1-product-market-availability.md).
      def market_exclusion_errors
        market_excluded_line_items.map do |line_item|
          req('cart', 'line_items',
              I18n.t('spree.cart_line_item.not_available_in_market', li_name: line_item.name, market: @cart.market.name),
              code: 'not_available_in_market')
        end
      end

      # Variants and products come from the cart's own (lazily preloaded)
      # lines, so a list of carts pays no query per cart; only restricted
      # products read their markets. A discontinued line has its own
      # requirement; only excluded lines pay for that check.
      def market_excluded_line_items
        return [] if @cart.market.nil?

        @market_excluded_line_items ||= begin
          restricted = @cart.line_items.filter_map { |line_item| line_item.variant&.product }.select(&:market_availability).uniq
          ActiveRecord::Associations::Preloader.new(records: restricted, associations: :market_availability_entries).call
          excluded = @cart.line_items.select do |line_item|
            line_item.variant && !line_item.variant.product.available_in_market?(@cart.market)
          end
          excluded.reject { |line_item| discontinued?(line_item) }
        end
      end

      # The apply paths refuse a balance on a cart that buys a gift card, but
      # a gift card product added after the balance was applied gets past
      # them, so completion checks again.
      def gift_card_paid_with_balance?
        !@cart.payable_with_balance? && (@cart.gift_card_id.present? || @cart.using_store_credit?)
      end

      def gift_card_paid_with_balance_requirement
        req('payment', 'payment', I18n.t('spree.checkout_requirements.gift_card_paid_with_balance'), code: 'gift_card_paid_with_balance')
      end

      # Advisory rather than completion-only: a buyer has to be able to build
      # the order below the threshold and read how far off they are while
      # they can still add to it. Completion refuses it because the advisory
      # feed is included there too.
      def below_order_minimum?
        !@cart.staff_initiated? && @cart.below_order_minimum?
      end

      def order_minimum_requirement
        minimum = @cart.order_minimum
        shortfall = Spree::Money.new(@cart.order_minimum_shortfall, currency: minimum.currency)

        req('cart', 'order_minimum',
            I18n.t('spree.checkout_requirements.order_minimum_not_met',
                    minimum: minimum.display_amount.to_s, shortfall: shortfall.to_s),
            code: 'order_minimum_not_met')
      end

      # Discontinuation is checked at both levels: a product can stay active
      # while an individual variant hit its discontinue_on date after it
      # entered the cart.
      def stock_errors
        completion_line_items.filter_map do |line_item|
          if discontinued?(line_item)
            req('cart', 'line_items', I18n.t('spree.cart_line_item.discontinued', li_name: line_item.name), code: 'discontinued')
          elsif !line_item.sufficient_stock?
            req('cart', 'line_items', I18n.t('spree.cart_line_item.out_of_stock', li_name: line_item.name), code: 'out_of_stock')
          end
        end
      end

      # A rebuild drops a proposal no method can quote with only a transient
      # warning, so part of a line can be in no fulfillment. Advisory, so the
      # buyer reads it while they can still change the address or the cart.
      def undeliverable_errors
        return [] unless delivery_step_required? && @cart.fulfillments.any?

        undelivered_line_items.map do |line_item|
          req('delivery', 'line_items', I18n.t('spree.cart_line_item.delivery_unavailable', li_name: line_item.name),
              code: 'delivery_unavailable')
        end
      end

      # A line short of stock is packed short too; the stock check already
      # names it. Only lines short of a fulfillment pay for that check, so a
      # cart read stays at one query.
      def undelivered_line_items
        allocated = Spree::FulfillmentItem.where(fulfillment_id: @cart.fulfillments.select(:id))
                                          .group(:line_item_id).sum(:quantity)
        short = @cart.line_items.select { |line_item| allocated.fetch(line_item.id, 0) < line_item.quantity }
        return [] if short.empty?

        ActiveRecord::Associations::Preloader.new(records: short, associations: STOCK_CHECK_ASSOCIATIONS).call
        short.reject { |line_item| discontinued?(line_item) || !line_item.sufficient_stock? }
      end

      def discontinued?(line_item)
        line_item.variant.nil? || line_item.variant.discontinued? || line_item.variant.product.discontinued?
      end

      def completion_line_items
        @completion_line_items ||= @cart.line_items.includes(STOCK_CHECK_ASSOCIATIONS).to_a
      end

      # Rules are checked when a payment is added, but the cart can change
      # afterwards — grow past an order-total limit, move market — so a payment
      # not yet processed on a method the rules no longer offer is refused
      # here. One a provider has already taken or reserved money for is left
      # alone: refusing it would strand the money on a cart. Staff keying an
      # order in bypass rules, as they do everywhere else.
      def payment_rule_errors
        return [] if keyed_in_by_staff?

        excluded = @cart.payments.checkout.includes(payment_method: :payment_method_rules).filter_map(&:payment_method).
                   uniq.reject { |method| method.rules_pass?(@cart) }
        return [] if excluded.empty?

        [req('payment', 'payment', I18n.t('spree.checkout_requirements.payment_method_unavailable',
                                          name: excluded.map(&:name).to_sentence),
             code: 'payment_method_unavailable')]
      end

      # Advisory, so a buyer removed from the company their cart names reads
      # it while they can still choose another or remove it.
      # Placing it as a consumer sale instead would leave the draft order to
      # resolve to their remaining membership, which this purchase was not for.
      def company_unavailable_requirement
        req('address', 'company', I18n.t('spree.checkout_requirements.company_unavailable'), code: 'company_unavailable')
      end

      def delivery_step_required?
        @cart.delivery_step_required?
      end

      def delivery_method_selected?
        @cart.fulfillments.any? && @cart.fulfillments.all? { |fulfillment| fulfillment.delivery_method.present? }
      end

      def payment_required?
        @cart.payment_required?
      end

      # What checkout has to collect, which is the whole total unless an
      # arrangement collects only part of it up front.
      # A payment Spree is returning pays for nothing.
      def payment_satisfied?
        payments = if @cart.read_association_in_memory?(:payments)
                     @cart.payments.reject(&:has_invalid_status?)
                   else
                     @cart.payments.valid
                   end
        paid = payments.reject(&:unapplied?).sum(BigDecimal('0'), &:amount)

        paid >= @cart.amount_due_at_checkout
      end

      # Advisory rather than completion-only: the buyer has to be told the
      # reference is needed while they can still type it, not refused at the
      # end of checkout. Staff keying an order in are exempt — the buyer's PO
      # commonly arrives with the paperwork rather than at the till.
      #
      # Reported against `address` rather than `payment`: payment is dropped
      # from the steps of a cart that owes nothing, and a requirement naming a
      # step the buyer never visits is one they cannot clear.
      def po_number_missing?
        @cart.po_number.blank? && @cart.po_number_required? && !keyed_in_by_staff?
      end

      # Required order fields a shopper can fill in and has not. Like the PO
      # number, they are shopper input, so an order staff key in is never
      # blocked on them.
      def missing_custom_field_requirements
        return [] if keyed_in_by_staff?

        required = @cart.required_storefront_writable_custom_field_definitions
        return [] if required.empty?

        filled = @cart.filled_custom_field_definition_ids
        step = custom_field_step
        required.reject { |definition| filled.include?(definition.id) }.map do |definition|
          req(step, definition.full_key, I18n.t('spree.checkout_requirements.custom_field_required', label: definition.label),
              code: 'custom_field_required')
        end
      end

      # One per line that lacks a field its product requires. Reported on the
      # cart step, beside the line, where the shopper types it in.
      def missing_line_item_custom_field_requirements
        return [] if keyed_in_by_staff?

        return [] unless @cart.store&.line_item_custom_fields_offered?

        line_items = @cart.line_items.to_a
        return [] if line_items.empty?

        ActiveRecord::Associations::Preloader.new(records: line_items, associations: LINE_ITEM_FIELD_ASSOCIATIONS).call

        line_items.flat_map do |line_item|
          filled = line_item.filled_custom_field_definition_ids
          missing = line_item.required_storefront_writable_custom_field_definitions.reject { |definition| filled.include?(definition.id) }
          missing.map do |definition|
            message = I18n.t('spree.checkout_requirements.line_item_custom_field_required', label: definition.label, item: line_item.name)
            req('cart', definition.full_key, message, code: 'custom_field_required').merge(line_item_id: line_item.prefixed_id)
          end
        end
      end

      # The last step before completion, where storefronts collect order
      # details: `payment`, or the step before it on a cart that owes nothing,
      # which has no payment step to clear it on.
      def custom_field_step
        return 'payment' unless @cart.is_a?(Spree::Cart)

        @cart.has_checkout_step?('payment') ? 'payment' : @cart.final_checkout_step
      end

      # Narrower than {Spree::Purchase::QuantityRules#staff_initiated?} on
      # purpose. A buyer's PO reference commonly arrives with the paperwork,
      # so only an order someone actually keyed in is excused — a draft with
      # no recorded creator still has to ask for it. Quantity terms take the
      # wider exemption: any draft order is the admin surface, and refusing
      # staff there would make an agreed exception impossible to record.
      def keyed_in_by_staff?
        @cart.respond_to?(:created_by_id) && @cart.created_by_id.present?
      end

      def req(step, field, message, code: nil)
        { step: step, field: field, code: code || "#{field}_required", message: message }
      end
    end
  end
end
