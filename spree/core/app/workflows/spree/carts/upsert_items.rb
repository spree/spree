module Spree
  module Carts
    # Applies a batch of item changes to a cart in one pass — the single gate
    # for every item mutation that is not a plain add-increment (bulk
    # payloads, a quantity edit, a removal). AddItem stays the increment
    # ("add 2 more"); this workflow SETS quantity, and quantity zero removes.
    #
    # Two things make it worth a workflow rather than a loop over AddItem.
    # Extensions get one veto point covering every non-increment path, and
    # the cart recalculates ONCE for the whole batch instead of once per
    # item — the money math is the expensive part, so a dozen items cost
    # roughly one item's work.
    #
    # Rejections are per item, not per batch: a validate handler that vetoes
    # one line skips that line and the rest still apply, so a customer
    # restoring a saved cart keeps everything still purchasable and hears
    # about what was dropped. The skipped items come back as +warnings+
    # (see Spree::Carts::ItemWarning) beside a successful result.
    class UpsertItems < Spree::Workflow
      hooks :validate, :after_items_upserted

      # Readers a :validate handler uses. variant/quantity/metadata describe
      # the item currently being validated — the same reader names AddItem
      # exposes, so one handler class registers on both keys unchanged.
      # +items+ is the whole resolved batch, for rules that need to see it
      # (a per-order unit cap, a mixed-category restriction).
      attr_reader :variant, :quantity, :metadata, :items, :warnings

      # @param cart [Spree::Cart, Spree::Order]
      # @param items [Array<Hash>] :variant_id (prefixed or raw), :quantity,
      #   :metadata, :price, :custom_fields, :line_item_id. Quantity defaults
      #   to 1; zero or less removes. An entry lands on the line of the variant
      #   holding the same :custom_fields (`[{ key:, value: }]`), or on the line
      #   :line_item_id names, whose custom fields it then changes in place. A
      #   removal naming only the variant removes every line of it.
      #   :price is tri-state — absent leaves pricing to the resolver, an
      #   amount negotiates the line (+price_source: 'manual'+), an explicit
      #   nil reverts a negotiated line to catalog pricing. Admin surface
      #   only (draft orders); refused once the order is placed.
      # @param orderable_variants [ActiveRecord::Relation<Spree::Variant>, nil]
      #   what an add may name; the store's variants when nil
      # @param replace [Boolean] whether +items+ is the whole cart: every line
      #   no entry lands on is removed
      # @return [Spree::ServiceModule::Result] value is the cart
      def perform(cart:, items:, orderable_variants: nil, replace: false)
        super
        @warnings = []

        # A cart a completion attempt holds, or one a gateway has already
        # taken money for, must not change under the purchase it supplies —
        # emptied, it can no longer complete and the buyer stays charged
        # without an order. The Store API fences this under its cart lock;
        # direct callers (the out-of-stock sweep on a cart read, the
        # line-item removal job) have to be refused here.
        step :guard_completion_claim

        step :resolve_items
        return success(cart) if resolved_items.empty?

        # Before the transaction: both may be external systems, and a database
        # transaction held open across a network call is how a slow warehouse
        # becomes a table of stuck locks.
        external_step :check_availability
        external_step :resolve_prices

        ApplicationRecord.transaction do
          # Again under the row lock: the external steps above can take a
          # while, and the cart may have been claimed or paid since.
          step :guard_completion_claim_in_lock
          step :apply_items
          step :handle_stock_reservations if cart.in_checkout?
          step :recalculate, with: -> { Spree.cart_recalculate_workflow } if recalculate?
          run_hooks :after_items_upserted
        end

        # Warnings ride on the cart itself — the same channel the
        # out-of-stock sweep uses — so they reach the serializer without
        # every caller forwarding them by hand. Set after the reload, which
        # would otherwise drop them.
        cart.reload
        cart.warnings |= warnings.map(&:to_h) if warnings.any?

        success(cart)
      end

      private

      attr_reader :resolved_items

      # Draft orders (the admin path, Spree::Orders::UpsertItems) carry no
      # completion claim — only a cart does. Read from a fresh copy of the
      # row: the caller's instance may predate the claim. Mirrors
      # Spree::Carts::AddItem, with the same error code.
      def guard_completion_claim
        return unless guarded_cart?
        return unless completion_holds?(Spree::Cart.find(cart.id))

        reject_claimed_cart
      end

      def guard_completion_claim_in_lock
        return unless guarded_cart?
        # Uncached: the query cache could answer the settlement queries with
        # the unlocked read +guard_completion_claim+ made before the lock.
        return unless Spree::Cart.uncached { completion_holds?(Spree::Cart.lock.find(cart.id)) }

        reject_claimed_cart
      end

      def guarded_cart?
        cart.is_a?(Spree::Cart) && cart.persisted?
      end

      # A finished cart answers false to +completion_claimed?+ (finalize
      # clears the claim) and is refused on its own.
      def completion_holds?(fresh_cart)
        fresh_cart.completed_at.present? || fresh_cart.completion_claimed?
      end

      def reject_claimed_cart
        failure(cart, code: 'completion_in_progress', message: I18n.t('spree.cart_completion_in_progress'))
      end

      # The cart side recalculates here because nothing else will. The order
      # side overrides this: admin edits run items, fulfillments and coupons
      # as one pipeline and recalculate once at the end of it.
      def recalculate?
        true
      end

      # A customer restoring a saved cart should keep whatever is still
      # purchasable, so a bad line becomes a warning. A merchant editing an
      # order should not: a struck-out or repriced row silently not applying
      # is worse than the edit failing, so the order twin turns this off.
      def partial_success?
        true
      end

      # One pass for lookup and currency checks, before anything is written,
      # so a batch naming an unknown variant fails before it has half
      # applied.
      def resolve_items
        store = cart.store || Spree::Current.store
        requested_items = Array(items).map { |item_params| item_params.to_h.deep_symbolize_keys }
        prefetch_added_variants(store, requested_items)

        @resolved_items = requested_items.filter_map do |item_params|
          quantity = (item_params[:quantity] || 1).to_i
          line_item = named_line_item(item_params[:line_item_id])
          variant = line_item&.variant || resolve_variant(store, item_params[:variant_id], removing: quantity <= 0)
          next if variant.nil?

          Spree::Carts::ResolvedItem.new(
            variant: variant,
            line_item: line_item,
            quantity: quantity,
            metadata: item_params[:metadata].to_h,
            custom_fields: item_params[:custom_fields].presence,
            price_provided: item_params.key?(:price),
            price: parse_manual_price(item_params[:price])
          )
        end

        # The line each entry lands on, known before the stock and quantity
        # checks, which count the variant's other lines. Matching reads what
        # the shopper wrote on the variant's lines.
        line_item_associations = if @resolved_items.any?(&:custom_fields)
                                   Spree::Checkout::DefaultRequirements::LINE_ITEM_FIELD_ASSOCIATIONS
                                 else
                                   :custom_fields
                                 end
        ActiveRecord::Associations::Preloader.new(records: cart.line_items.to_a, associations: line_item_associations).call
        @resolved_items.each { |item| item.line_item ||= matching_line_item(item) unless variant_only_removal?(item) }
        remove_unlisted_lines if @replace

        # Price overrides are pre-placement only. reject! rather than
        # failure(cart, message), which would drop the message.
        if cart.completed? && @resolved_items.any?(&:price_provided)
          errors.add(:base, :price_override_not_allowed, message: I18n.t('spree.cart_line_item.price_override_not_allowed'))
          reject!(nil, cart)
        end
      end

      # A whole-cart batch removes the lines it does not land on. A removal
      # naming only a variant lands on none, so its lines go too.
      def remove_unlisted_lines
        unlisted = cart.line_items.to_a - @resolved_items.filter_map(&:line_item)
        ActiveRecord::Associations::Preloader.new(records: unlisted, associations: :variant).call

        unlisted.each do |line_item|
          @resolved_items << Spree::Carts::ResolvedItem.new(variant: line_item.variant, line_item: line_item, quantity: 0)
        end
      end

      # Never coerced — "12,50".to_d is 12, a mispriced order. finite? is not
      # redundant: BigDecimal parses "NaN"/"Infinity" and neither is negative.
      #
      # @param value [Object] raw price from the request
      # @return [BigDecimal, nil] parsed amount, or nil for an explicit revert
      def parse_manual_price(value)
        return nil if value.nil?

        if cart.completed?
          errors.add(:base, :price_override_not_allowed, message: I18n.t('spree.cart_line_item.price_override_not_allowed'))
          reject!(nil, cart)
        end

        parsed = BigDecimal(value.to_s)
        if parsed.negative? || !parsed.finite?
          errors.add(:base, :invalid_price, message: I18n.t('spree.cart_line_item.invalid_price'))
          reject!(nil, cart)
        end

        parsed
      rescue ArgumentError
        errors.add(:base, :invalid_price, message: I18n.t('spree.cart_line_item.invalid_price'))
        reject!(nil, cart)
      end

      # Only external inventory is asked here: Spree's own records are already
      # checked by the line item's availability validator on save, and two
      # answers that can disagree is worse than one.
      def check_availability
        @unsupplyable_variant_ids = Set.new
        return if cart.store.nil? || cart.store.internal_inventory?

        return if additions.empty?

        result = Spree::Carts::CheckAvailability.call(
          cart: cart,
          items: additions.uniq { |item| item.variant.id }.map { |item| { variant: item.variant, quantity: batch_variant_quantity(item.variant) } }
        )
        failure(cart, result.error) if result.failure?

        @unsupplyable_variant_ids = Array(result.value).map { |variant, _quantity| variant.id }.to_set
      end

      # One provider round per batch rather than one per line: a fifty-line
      # cart restore must not become fifty calls to an ERP. Lines arriving
      # with a negotiated price are not asked about — the caller already
      # answered; reverts still are, they need the catalog answer back. Nor
      # are saved lines that may not be re-priced (a placed order's), whose
      # answer apply_resolved_price would only throw away.
      def resolve_prices
        priceable = additions.reject { |item| item.manual_price? || keeps_saved_price?(item) }
        return if priceable.empty?

        probes = priceable.map do |item|
          Spree::Carts::PriceItems.probe(cart: cart, variant: item.variant, quantity: item.quantity)
        end

        result = Spree::Carts::PriceItems.new.call(cart: cart, line_items: probes)
        failure(cart, result.error) if result.failure?

        # Keyed by quantity too: a variant's lines are priced on their own quantity.
        @resolved_prices = Array(result.value).index_by { |probe, _price| [probe.variant_id, probe.quantity] }
      end

      def additions
        @additions ||= resolved_items.reject(&:remove?)
      end

      def keeps_saved_price?(item)
        return false if item.price_provided

        # The entry's own line: a variant's lines are kept apart by what the
        # shopper wrote on them.
        line_item = item.line_item
        line_item.present? && !line_item.should_update_price?
      end

      # A saved line is re-priced only when the line itself allows it
      # (Spree::LineItem#should_update_price?): never once its order is
      # placed, and never a negotiated price.
      def apply_resolved_price(line_item)
        return unless line_item.new_record? || line_item.should_update_price?

        resolution = resolved_prices[[line_item.variant_id, line_item.quantity]]
        return if resolution.blank?

        _probe, price = resolution
        Spree::Carts::PriceItems.apply([[line_item, price]], persist: false)
      end

      def resolved_prices
        @resolved_prices ||= {}
      end

      # Applies the entry's price directive on top of whatever the resolver
      # answered: an amount stamps the line manual (and detaches it from any
      # matched price list), an explicit nil clears the marker and hands the
      # line back to the resolution already fetched for this batch.
      def apply_price_directive(item, line_item)
        return unless item.price_provided

        if item.manual_price?
          line_item.assign_attributes(
            price: item.price,
            price_source: Spree::LineItem::MANUAL_PRICE_SOURCE,
            price_list_id: nil
          )
          # The quantity-change callback must not re-ask the provider for a
          # price this save already carries.
          line_item.price_resolved = true
        else
          line_item.assign_attributes(price_source: nil, price_list_id: nil)
          apply_resolved_price(line_item)
        end
      end

      def unsupplyable?(item)
        @unsupplyable_variant_ids.include?(item.variant.id)
      end

      def apply_items
        # What the cart holds of each variant before any entry applies, for
        # the stock fallback to compare the applied cart against.
        units_before_batch

        # Lines that shrink go first, so a batch moving units between two lines
        # of a variant is checked for stock against what it frees up. Each
        # entry keeps its own index for any warning it raises.
        applied_order.each do |item, index|
          # Again, for a line an earlier entry of this batch added or removed.
          if item.line_item&.destroyed?
            # A removal of a line an earlier entry already removed has nothing left to do.
            next if item.remove?

            item.line_item = nil
          end
          item.line_item ||= matching_line_item(item) unless variant_only_removal?(item)
          next unless validated?(item, index)

          line_item = item.line_item

          if item.remove?
            remove_lines(item, index)
            next
          end

          # A provider that already quoted this line is proof the currency is
          # sellable, even when the local catalog holds no price for it — an
          # external system can be the only source for a currency. A
          # negotiated price is a quote too, made by the merchant, and so is
          # the price a saved line keeps.
          resolved_price = resolved_prices[[item.variant.id, item.quantity]]&.at(1)
          if !item.manual_price? && !keeps_saved_price?(item) &&
             resolved_price&.amount.nil? && item.variant.amount_in(cart.currency).nil?
            message = I18n.t('spree.cart_line_item.currency_unavailable', li_name: item.variant.name, currency: cart.currency)
            failure(item.variant, message) unless partial_success?

            warn(index, item, :currency_unavailable, message)
            next
          end

          if unsupplyable?(item)
            message = I18n.t('spree.selected_quantity_not_available', item: item.variant.name.inspect)
            failure(item.variant, message) unless partial_success?

            warn(index, item, :selected_quantity_not_available, message)
            next
          end

          apply_item(item, line_item, index)
        end
      end

      # Dispatches :validate for one item with that item's readers bound, and
      # converts a handler's rejection into a warning instead of failing the
      # batch. FailureSignal is what reject! raises; catching it here is the
      # deliberate difference between this workflow and every other one.
      def validated?(item, index)
        bind_current_item(item)
        # Core behaviour rather than a hook: an agreement's quantity terms are
        # what the merchant sold. Removals are exempt — a buyer must always be
        # able to empty a line, whatever the rules now say about holding it.
        check_quantity_rules(item) unless item.remove?
        run_hooks :validate
        true
      rescue Spree::Workflow::FailureSignal
        raise unless partial_success?

        rejection = errors
        @errors = nil
        warnings << Spree::Carts::ItemWarning.new(
          item_index: index,
          variant: item.variant,
          code: rejection.details.values.flatten.first&.dig(:error) || :rejected,
          message: rejection.full_messages.to_sentence
        )
        false
      ensure
        bind_current_item(nil)
      end

      # This workflow SETS the line's quantity, so the submitted number is
      # already the line's resulting one; the variant's other lines, kept
      # apart by what the shopper wrote on them, count towards the rule too.
      def check_quantity_rules(item)
        # The variant's other lines as they stand, earlier entries of this
        # batch applied, count towards the rule too.
        message = cart.quantity_rule_violation(item.variant, item.quantity + cart.variant_quantity(item.variant.id, except: item.line_item))
        return if message.nil?

        # A symbolic type rather than a bare string, so the warning this
        # becomes carries `quantity_rule_violated` as its code — a client
        # switching on the code must not be handed the sentence.
        errors.add(:base, :quantity_rule_violated, message: message)
        failure(cart, errors)
      end

      def bind_current_item(item)
        @variant = item&.variant
        @quantity = item&.quantity
        @metadata = item&.metadata || {}
      end

      def apply_item(item, line_item, index)
        if line_item
          line_item.quantity = item.quantity
          line_item.metadata = line_item.metadata.merge(item.metadata) if item.metadata.present?
        else
          line_item = cart.line_items.new(
            quantity: item.quantity,
            variant: item.variant,
            options: { currency: cart.currency }
          )
          line_item.metadata = item.metadata if item.metadata.present?
        end

        line_item.storefront_custom_field_values = item.custom_fields if item.custom_fields

        created = line_item.new_record?
        # A cart quotes the batch once, and a draft when its pipeline finishes.
        # A placed order never quotes again, so its new line quotes itself.
        line_item.skip_tax_estimation = true if created && !cart.completed?
        # Before the save, so the resolved price rides the same write and the
        # quantity-change callback sees the line as already priced.
        apply_resolved_price(line_item)
        apply_price_directive(item, line_item)

        # A line that won't save — most often the stock availability
        # validator — is this item's problem, not the batch's. Failing here
        # would roll back every other line, which is exactly what a customer
        # restoring a saved cart must not lose.
        return if line_item.save

        refuse_custom_fields(line_item, index)
        failure(line_item) unless partial_success?

        warn(index, item, line_item.errors.details.values.flatten.first&.dig(:error) || :invalid,
             line_item.errors.full_messages.to_sentence)
      end

      # Re-holds the whole cart, so a line elsewhere in it that has since run
      # out (or lost its stock to a discontinued variant) fails the check even
      # when this batch only takes stock back. A batch that only shrinks or
      # removes lines keeps its changes: refusing it would leave the shopper
      # unable to empty a cart they cannot buy, and the line-removal job would
      # leave a discontinued variant sitting in it. The short line is for the
      # out-of-stock sweep and completion to catch. The failed Reserve's
      # partial writes roll back to the savepoint, and the holds the batch no
      # longer needs are trimmed instead.
      def handle_stock_reservations
        result = nil
        ApplicationRecord.transaction(requires_new: true) do
          result = Spree::StockReservations::Reserve.call(cart: cart)
          raise ActiveRecord::Rollback if result.failure?
        end
        return if result.success?
        return trim_stock_reservations if only_shrinks?

        failure(cart, result.error)
      end

      # Whether the batch only gave stock back: no variant ends up with more
      # units in the cart than it held before the batch. Read from the lines
      # as they were saved, not from the entries as sent: a removal a
      # :validate handler vetoed, or a line added back under another entry,
      # counts as what it left in the cart. Counted per variant, as stock is.
      def only_shrinks?
        units_by_variant(cart.line_items.reset).all? do |variant_id, units|
          units <= units_before_batch.fetch(variant_id, 0)
        end
      end

      def units_before_batch
        @units_before_batch ||= units_by_variant(cart.line_items)
      end

      def units_by_variant(line_items)
        line_items.select(&:persisted?).group_by(&:variant_id).transform_values { |lines| lines.sum(&:quantity) }
      end

      # A removed line's holds went with it (LineItem destroys them); a
      # shortened line gives back what it holds past its new quantity. The
      # cart's levels are locked first, in id order, as Reserve and the expiry
      # sweep lock them, and the holds read after: a sweep or another
      # checkout cannot change a hold between it being read and trimmed.
      def trim_stock_reservations
        Spree::StockLevel.
          where(id: Spree::StockReservation.for_order(cart).select(:stock_level_id)).
          order(:id).lock.pluck(:id)

        cart.line_items.reset.each do |line_item|
          reservations = line_item.stock_reservations.reset.sort_by(&:quantity)
          excess = reservations.sum(&:quantity) - line_item.quantity

          reservations.each do |reservation|
            break unless excess.positive?

            if reservation.quantity <= excess
              excess -= reservation.quantity
              reservation.destroy!
            else
              reservation.update!(quantity: reservation.quantity - excess)
              excess = 0
            end
          end
        end
      end

      # A refused field is the request's mistake, not a line gone stale, so it
      # fails the batch rather than becoming a warning. Each error is reported
      # under the entry it came from (`items[0].custom_fields.custom.engraving`).
      def refuse_custom_fields(line_item, index)
        refused = line_item.errors.select { |error| error.attribute.to_s.start_with?('custom_fields') }
        return if refused.empty?

        refused.each { |error| errors.import(error, attribute: "items[#{index}].#{error.attribute}") }
        failure(cart, errors)
      end

      # A line that issued gift cards refuses to go (see LineItem).
      def remove_lines(item, index)
        lines_to_remove(item).reject(&:destroy).each do |kept|
          failure(kept) unless partial_success?

          warn(index, item, :not_removable, kept.errors.full_messages.to_sentence)
        end
      end

      # A removal naming only the variant removes every line of it, whatever
      # the shopper wrote on them; one naming a line or its custom fields
      # removes that line.
      def lines_to_remove(item)
        return Array(item.line_item) unless variant_only_removal?(item)

        cart.line_items.select { |line_item| line_item.variant_id == item.variant.id && line_item.persisted? }
      end

      # The entries with their request index, in the order they are applied:
      # lines that shrink first. The stock check reads the batch in this order
      # too, so it asks about what the batch leaves behind.
      def applied_order
        @applied_order ||= resolved_items.each_with_index.sort_by { |item, index| [shrinks_line?(item) ? 0 : 1, index] }
      end

      def shrinks_line?(item)
        item.remove? || (item.line_item.present? && item.quantity < item.line_item.quantity)
      end

      def variant_only_removal?(item)
        item.remove? && item.line_item.nil? && item.custom_fields.nil?
      end

      # The variant's line holding the entry's custom field values, or nil.
      def matching_line_item(item)
        custom_field_arguments = item.custom_fields ? { custom_fields: item.custom_fields } : {}
        Spree.line_item_by_variant_finder.new.execute(owner: cart, variant: item.variant, **custom_field_arguments)
      end

      # What the cart will hold of a variant once the batch applies, for the
      # stock check asked before anything is written: each line the batch sets
      # (the last entry for a line wins, as it does when applied) plus the
      # lines no entry touches. Lines are kept apart by what the shopper wrote
      # on them, but stock counts the variant.
      def batch_variant_quantity(variant)
        entries = applied_order.map(&:first).select { |item| item.variant.id == variant.id }
        # A removal naming only the variant empties it: only later entries count.
        cleared = entries.rindex { |item| variant_only_removal?(item) }
        entries = entries.drop(cleared + 1) if cleared

        final = entries.index_by { |item| item.line_item&.id || [:new, Spree::HasCustomFields.storefront_entries(item.custom_fields)] }.values
        targeted = entries.filter_map(&:line_item)
        untouched = cleared ? [] : cart.line_items.select { |line| line.variant_id == variant.id && line.persisted? && targeted.exclude?(line) }
        final.reject(&:remove?).sum(&:quantity) + untouched.sum(&:quantity)
      end

      # A line of this cart the entry names by id: the line whose quantity or
      # custom fields it changes. Never another cart's line.
      def named_line_item(line_item_id)
        return if line_item_id.blank?

        cart.line_items.detect { |line_item| line_item.id.to_s == line_item_id.to_s || line_item.prefixed_id == line_item_id.to_s } ||
          raise(ActiveRecord::RecordNotFound.new("Line item '#{line_item_id}' not found in this cart", 'Spree::LineItem', 'id', line_item_id))
      end

      # Adds resolve through the store, so a variant belonging to another
      # tenant is a 404 rather than a cross-store add. Removals resolve
      # through the cart's own items instead: the line is already there, and
      # a product that has since been deleted or unpublished has left
      # store.variants — refusing to remove it would strand the customer
      # with a line they cannot get rid of.
      def resolve_variant(store, variant_id, removing: false)
        return nil if variant_id.blank?

        if removing
          cart.line_items.detect { |line_item| line_item.variant_id.to_s == variant_id.to_s }&.variant ||
            Spree::Variant.with_deleted.find_by_param(variant_id)
        else
          variant = @added_variants[variant_param_id(variant_id)]
          # +orderable_variants+ narrows what a request may add. A line already
          # in the cart is a quantity edit and resolves as before — checkout
          # judges it — so one stale line cannot fail a whole cart's update.
          if variant && orderable_variants && cart.line_items.none? { |line_item| line_item.variant_id == variant.id }
            variant = nil unless @orderable_added_variant_ids.include?(variant.id)
          end

          variant || raise(ActiveRecord::RecordNotFound.new("Variant '#{variant_id}' not found in this store", 'Spree::Variant', 'id', variant_id))
        end
      end

      # Every variant the batch adds, looked up through the store in one
      # query rather than one per item, and which of them the buyer may order.
      def prefetch_added_variants(store, requested_items)
        ids = requested_items.filter_map do |item_params|
          variant_param_id(item_params[:variant_id]) if (item_params[:quantity] || 1).to_i.positive?
        end

        @added_variants = ids.empty? ? {} : store.variants.where(id: ids.uniq).preload_associations_lazily.index_by(&:id)
        Spree::Stock::Quantifier.preload(@added_variants.values)
        @orderable_added_variant_ids = if orderable_variants && @added_variants.any?
                                         orderable_variants.where(id: @added_variants.keys).pluck(:id).to_set
                                       else
                                         Set.new
                                       end
      end

      # The id a variant param names: a prefixed id, or a bare integer id
      # kept for backwards compatibility.
      #
      # @return [Integer, nil]
      def variant_param_id(param)
        return nil if param.blank?

        Spree::Variant.decode_prefixed_id(param) || (param.to_s.to_i if param.to_s.match?(/\A\d+\z/))
      end

      def warn(index, item, code, message)
        warnings << Spree::Carts::ItemWarning.new(item_index: index, variant: item.variant, code: code, message: message)
      end
    end
  end
end
