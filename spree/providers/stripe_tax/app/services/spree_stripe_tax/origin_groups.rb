module SpreeStripeTax
  # One group per Stripe calculation. Stripe takes one ship-from, one
  # exemption answer and one shipping tax code per calculation. A line item
  # is split by the units each shipment sends, so two shipments from one
  # warehouse with different shipping tax codes are two calculations and the
  # product amount is not sent twice.
  class OriginGroups
    Group = Struct.new(:origin, :exempt, :items, keyword_init: true) do
      # @return [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem>]
      def records
        items.map(&:item)
      end

      # @return [Boolean] whether the group is only shipping charges
      def shipping_only?
        records.all?(Spree::Fulfillment)
      end
    end

    # The units of one item sent from one origin, and their share of the
    # item's discounted amount in minor units.
    Portion = Struct.new(:item, :quantity, :minor, keyword_init: true)

    # @param owner [Spree::Cart, Spree::Order]
    # @param items [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem>]
    # @param exemptions [Array<Spree::TaxExemption>]
    def initialize(owner:, items:, exemptions:)
      @owner = owner
      @items = Array(items)
      @exemptions = Array(exemptions)
    end

    # @return [Array<SpreeStripeTax::OriginGroups::Group>]
    def call
      buckets = {}
      items.each do |item|
        exempt = exempt?(item)
        portions_for(item).each do |origin, code, portion|
          # A free product stays. Shipping beside it can still be taxable, and
          # dropping the product leaves that shipment unquoted.
          key = [origin&.id, exempt, code]
          buckets[key] ||= Group.new(origin: origin, exempt: exempt, items: [])
          buckets[key].items << portion
        end
      end
      buckets.values
    end

    private

    attr_reader :owner, :items, :exemptions

    # Live shipments split the line. With none, the whole amount uses the
    # shipment's own location, or the store's fallback origin.
    def portions_for(item)
      minor = Spree::Money::Rounding.to_minor_units(CalculationPresenter.basis_for(item), owner.currency)
      quantity = CalculationPresenter.quantity_for(item)
      units = item.is_a?(Spree::LineItem) ? units_by_code(item) : nil
      if units.blank?
        return [[*origin_and_code(item), Portion.new(item: item, quantity: quantity, minor: minor)]]
      end

      # Units no live shipment carries, such as those of a canceled one, join
      # the first one, where core adds them back. The quantity and amount stay
      # the whole line.
      unshipped = quantity - units.values.sum
      if unshipped.negative?
        raise Spree::Tax::CalculationRefused.new(
          I18n.t('spree.integrations.stripe_tax.errors.units_mismatch'),
          provider_key: SpreeStripeTax::PROVIDER_ID
        )
      end
      units[units.keys.first] += unshipped

      shares = Spree::Adjusters::LargestRemainder.largest_remainder_shares(minor, units.values)
      units.keys.zip(units.values, shares).map do |(location, code), location_quantity, share|
        [location, code, Portion.new(item: item, quantity: location_quantity, minor: share)]
      end
    end

    # A shipment, and a fee on one, go with that shipment's location and
    # shipping tax code.
    def origin_and_code(item)
      shipment = item.is_a?(Spree::Fulfillment) ? item : item.try(:fulfillment)
      return [shipment.stock_location, CalculationPresenter.tax_code_for(shipment)] if shipment

      [SpreeStripeTax.origin_location(owner, item: item), nil]
    end

    # Replacement units belong to an exchange, which is quoted on its own.
    # A blank shipping tax code and an explicit one are different groups:
    # Stripe's default is not treated as the same code.
    # Sorted as the owner orders its shipments, so the first live one is the
    # same on every estimate.
    def units_by_code(line_item)
      line_item.fulfillment_items.includes(fulfillment: :stock_location).
        reject { |unit| unit.replacement? || unit.fulfillment.nil? || unit.fulfillment.canceled? }.
        sort_by { |unit| [unit.fulfillment.created_at, unit.fulfillment.id] }.
        group_by { |unit| [unit.fulfillment.stock_location, CalculationPresenter.tax_code_for(unit.fulfillment)] }.
        transform_values { |units| units.sum(&:quantity) }
    end

    # Whether an exemption covers the item and the destination.
    # Exchange lines use the original line item when available.
    def exempt?(item)
      address = owner.tax_address
      return false if address.nil?

      subject = item.is_a?(Spree::ExchangeLineItem) ? (item.line_item || item) : item
      exemptions.any? do |exemption|
        exemption.covers_item?(subject) && exemption.covers_jurisdiction?(address.country_code, address.state_code)
      end
    end
  end
end
