module Spree
  module Purchase
    # Tax location and pre-tax sums shared by Spree::Cart and Spree::Order.
    module Taxation
      TAX_CARRIER_ASSOCIATIONS = [{ selected_delivery_rate: :delivery_method }, { delivery_rates: :delivery_method }, :stock_location].freeze

      # The address tax is computed against, honoring the store's
      # tax_using_ship_address preference.
      #
      # @return [Spree::Address, nil]
      def tax_address
        Spree::StorePreferences.read(store, :tax_using_ship_address) ? ship_address : bill_address
      end

      # Where one item's tax is due. A sale is taxed where the customer takes
      # the goods, so a pickup's items are taxed at its counter; everything
      # else at #tax_address. A charge no fulfillment carries follows the
      # order, and an order with no address whose fulfillments are all
      # collected from one counter is taxed there. Pricing keeps reading
      # #tax_country, which a pickup does not move.
      #
      # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem]
      # @param fulfillment [Spree::Fulfillment, nil] the one carrying the item
      # @param shared_pickup [Proc] reads the counter an address-less order is collected from
      # @return [Spree::Address, nil]
      def tax_address_for(item, fulfillment: carrying_fulfillment(item), shared_pickup: -> { shared_pickup_address })
        return fulfillment.pickup_address || tax_address if fulfillment

        tax_address || shared_pickup.call
      end

      # Where each of the given items' tax is due, as #tax_address_for gives it,
      # read in one pass rather than once per item.
      #
      # @param items [Array]
      # @return [Hash{Object => Spree::Address, nil}]
      def tax_destinations(items)
        carriers = carrying_fulfillments(items)
        shared = nil
        shared_pickup = -> { (shared ||= [shared_pickup_address]).first }
        items.index_with { |item| tax_address_for(item, fulfillment: carriers[item], shared_pickup: shared_pickup) }
      end

      # Every distinct place this sale's tax is due, or that of the given items.
      #
      # @param items [Array] defaults to every taxable item
      # @return [Array<Spree::Address>]
      def tax_addresses(items = taxable_items)
        tax_destinations(items).values.compact.
          uniq { |address| [address.country_code, address.state_code, address.postal_code, address.city, address.address1, address.address2] }
      end

      # The country whose tax applies. Before the customer enters an address
      # that is the market's own country, which is what lets a storefront show
      # tax-inclusive prices from the first page view.
      #
      # @return [Spree::Country, nil]
      def tax_country
        tax_address&.country || market&.default_country || store&.default_country
      end

      # The tax engine for this sale, chosen by its market. Falls back to the
      # store-wide default when the market names none, or when there is no
      # market yet (an empty cart before currency resolution).
      #
      # @return [Spree::TaxProvider::Base]
      def tax_provider
        market&.tax_provider_instance || tax_provider_class.new
      end

      # @return [Class<Spree::TaxProvider::Base>]
      def tax_provider_class
        market&.tax_provider_class || Spree.default_tax_provider.to_s.constantize
      end

      # Whether this sale's prices include tax, which its market decides. With
      # no market yet (an empty cart before currency resolution) the store's
      # default market answers.
      #
      # @return [Boolean]
      def tax_inclusive?
        (market || store&.default_market)&.tax_inclusive? || false
      end

      # The typed inputs every +estimate+ call carries. Assembled here rather
      # than at each call site so a single-item re-estimate reaches the provider
      # with the same buyer registration and exemption evidence as a full
      # recalculation — the provider replaces the item's rows either way, so a
      # partial call missing them would silently re-tax an exempt line.
      #
      # @return [Hash]
      def tax_estimate_inputs
        {
          tax_date: Time.current,
          tax_identifier: resolved_tax_identifier,
          exemptions: usable_exemptions,
          tax_inclusive: tax_inclusive?
        }
      end

      # Everything a provider taxes when +estimate+ is called without an
      # explicit item list: line items, fulfillments and fees.
      #
      # Customs duties are deliberately absent. A duty is an import charge
      # levied by the destination's customs authority, not a supply that a
      # domestic sales tax or VAT applies to — taxing it here would both
      # invent tax the merchant never owed and double-count against the
      # import VAT a landed-cost provider writes itself, as a TaxLine against
      # the duty fee. Providers that do tax duties (import VAT is levied on
      # the duty in most regimes) pass their own item list.
      #
      # Each set is read through a fresh scope rather than the cached
      # association: recalculation runs after adjusters have just written
      # fees, and an association loaded earlier in the same request (empty at
      # order creation, typically) would leave those rows untaxed.
      #
      # A line whose product tax does not apply to (Spree::Product#taxable?,
      # a gift card) is left out here, so every provider skips it.
      #
      # @return [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee>]
      def taxable_items
        tax_line_items.select(&:taxable?) + fulfillments.reload.to_a + fees.where.not(kind: 'duty').to_a
      end

      # The lines tax does not apply to. A provider sends none of them to its
      # engine and records each one's whole price as pre-tax.
      #
      # @return [Array<Spree::LineItem>]
      def untaxed_items
        tax_line_items.reject(&:taxable?)
      end

      # Read fresh for the reason given on #taxable_items, with the products
      # #taxable? asks loaded in one query.
      def tax_line_items
        line_items.reload.to_a.tap do |lines|
          ActiveRecord::Associations::Preloader.new(records: lines, associations: { variant: :product }).call
        end
      end

      # The buyer's tax registration to compute against: a checkout-time
      # override first, then the customer's own. Nil means treat the sale as a
      # consumer sale, which is the legally safe default — charging normal tax
      # to an unidentified buyer is a presumption EU law explicitly protects.
      #
      # A completed order reads its own frozen snapshot instead of resolving
      # again, so its tax can still be explained after the customer edits or
      # withdraws the registration.
      #
      # A business customer's own registration outranks the buyer's, because the
      # invoice is addressed to the entity rather than the person who placed the
      # order. Among a customer's registrations a verified one wins, then the
      # most recent — a plain fallback chain, which is why this is an
      # overridable method rather than a Dependencies seam.
      #
      # A cart whose payment was taken keeps the number it was paid with: a
      # colleague changing the company's meanwhile must not move the total. The
      # cart's own override is read as it stands: only its buyer changes it, and
      # not once the cart is paid for.
      #
      # @return [Spree::TaxIdentifier, nil]
      def resolved_tax_identifier
        return tax_identifier if is_a?(Spree::Order) && completed?
        return @held_tax_identifier.first if @held_tax_identifier

        return tax_identifier if tax_identifier

        paid_with = tax_identifier_snapshot_at_payment if is_a?(Spree::Cart)
        return Spree::TaxIdentifier.from_snapshot(paid_with) if paid_with && paid_with['source'] != 'override'

        company_tax_identifier || customer_tax_identifier
      end

      # Answers #resolved_tax_identifier in the block from one read, so a number
      # changed meanwhile cannot leave the total and what is recorded about it
      # naming different ones.
      def holding_tax_identifier
        @held_tax_identifier = [resolved_tax_identifier]
        yield
      ensure
        @held_tax_identifier = nil
      end

      def tax_total
        included_tax_total + additional_tax_total
      end

      # Sum of all line item amounts pre-tax
      def pre_tax_item_amount
        line_items.sum(:pre_tax_amount)
      end

      # Sum of all line item and fulfillment amounts pre-tax
      def pre_tax_total
        pre_tax_item_amount + fulfillments.sum(:pre_tax_amount)
      end

      # The resolver is swappable, so what it returns is host code. An entry
      # whose per-line overrides cannot name their line is not a narrower claim
      # but a wider one — the provider would read it as the whole order being
      # exempt — so it is dropped rather than trusted. Charging tax is the safe
      # direction: under-exempting surfaces as a customer query, over-exempting
      # is tax the merchant owes and never collected.
      #
      # Public because a provider filing the sale needs the same evidence core
      # hands it as an +estimate+ argument: an external engine commits its
      # document after placement, and resolving again there could file an
      # exemption the estimate never applied.
      #
      # A placed order answers from its frozen snapshot for that reason, the way
      # +resolved_tax_identifier+ does. Resolving live months later is not the
      # same evidence: a certificate lapses on its own date with nothing written
      # to it, can be revoked, and goes with its company when that is deleted —
      # so a credit for an exempt sale would be filed as a consumer refund and
      # declare tax the sale never collected. Orders placed before the snapshot
      # existed have none, and still resolve live.
      #
      # @return [Array]
      def usable_exemptions
        return frozen_tax_exemptions if frozen_tax_exemptions?

        resolved = Array(Spree.tax_resolve_exemptions_service.new.call(order: self).value)

        resolved.select do |exemption|
          next true unless exemption.respond_to?(:valid?)
          next true if exemption.valid?

          Rails.error.report(
            Spree::Tax::UnusableExemptionError.new(
              "Discarded an unusable tax exemption: #{exemption.errors.full_messages.to_sentence}"
            ),
            handled: true,
            context: { order_id: id, reason_code: exemption.try(:reason_code) },
            source: 'spree.core'
          )
          false
        end
      end

      private

      # Queried rather than read through the association, which pricing can
      # reach before the fulfillments exist and would leave cached empty.
      def shared_pickup_address
        addresses = fulfillments.where(nil).map(&:pickup_address)
        return if addresses.empty? || addresses.any?(&:nil?)

        addresses.first if addresses.map { |address| address.attributes.except('id') }.uniq.one?
      end

      def carrying_fulfillment(item)
        case item
        when Spree::Fulfillment then item
        when Spree::LineItem then item.fulfillments.first
        when Spree::Fee then item.fulfillment || item.line_item&.fulfillments&.first
        end
      end

      # Each item's carrying fulfillment as #carrying_fulfillment picks it, loaded
      # afresh with what #pickup_address reads, so the caller's own records,
      # which checkout reads again, are left without a cache from it.
      def carrying_fulfillments(items)
        line_item_ids = items.grep(Spree::LineItem).map(&:id) + items.grep(Spree::Fee).filter_map(&:line_item_id)
        # Joined, as +line_item.fulfillments+ is: a rebuilt cart can leave items naming a fulfillment that is gone.
        first_by_line = Spree::FulfillmentItem.joins(:fulfillment).where(line_item_id: line_item_ids).
                        group(:line_item_id).minimum(:fulfillment_id)
        ids = items.index_with do |item|
          case item
          when Spree::Fulfillment then item.id
          when Spree::LineItem then first_by_line[item.id]
          when Spree::Fee then item.fulfillment_id || first_by_line[item.line_item_id]
          end
        end
        loaded = Spree::Fulfillment.where(id: ids.values.compact).includes(TAX_CARRIER_ASSOCIATIONS).index_by(&:id)
        # A pickup's counter can be this sale's preferred location, read from this object as the fulfillment's own would.
        owner_key = is_a?(Spree::Cart) ? :cart : :order
        loaded.each_value { |fulfillment| fulfillment.association(owner_key).target = self if fulfillment[:"#{owner_key}_id"] == id }
        ids.transform_values { |id| loaded[id] }
      end

      # Carts always resolve live — a buyer's certificates legitimately change
      # while they shop, and the cart is priced again each time.
      #
      # Only nil is an absent snapshot. An empty one records that the sale found
      # no claim, and reading that as absent would let a certificate added later
      # explain a sale it was never part of.
      def frozen_tax_exemptions?
        is_a?(Spree::Order) && completed? && !applied_tax_exemptions.nil?
      end

      def frozen_tax_exemptions
        Array(applied_tax_exemptions).map { |snapshot| Spree::TaxExemption.from_snapshot(snapshot) }
      end

      # Read through the legal entity, never the node — a division holds no
      # registrations of its own.
      def company_tax_identifier
        best_of(company_legal_entity&.tax_identifiers)
      end

      def customer_tax_identifier
        best_of(customer&.tax_identifiers)
      end

      def best_of(identifiers)
        identifiers = identifiers.to_a
        identifiers.find(&:verified?) || identifiers.max_by(&:created_at)
      end
    end
  end
end
