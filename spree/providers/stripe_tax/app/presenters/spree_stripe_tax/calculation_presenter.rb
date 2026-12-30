module SpreeStripeTax
  # The body of one POST /v1/tax/calculations: one origin and one exemption answer.
  class CalculationPresenter
    # @param owner [Spree::Cart, Spree::Order]
    # @return [String] +shipping+ or +billing+, whichever address the store taxes by
    def self.address_source(owner)
      Spree::StorePreferences.read(owner.store, :tax_using_ship_address) ? 'shipping' : 'billing'
    end

    # An exchange line is quoted for the units that ship. A fulfillment has no
    # quantity of its own.
    #
    # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem]
    # @return [Integer]
    def self.quantity_for(item)
      return item.credited_quantity.to_i if item.is_a?(Spree::ExchangeLineItem)

      item.respond_to?(:quantity) ? item.quantity.to_i : 1
    end

    # The discounted amount. The cache key and the request body both read it
    # here, so the two cannot drift.
    #
    # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem]
    # @return [BigDecimal]
    def self.basis_for(item)
      item.respond_to?(:taxable_basis) ? item.taxable_basis : item.amount
    end

    # Blank when the category has no code. Stripe then uses its default.
    #
    # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem]
    # @return [String, nil]
    def self.tax_code_for(item)
      category = if item.is_a?(Spree::ExchangeLineItem)
                   item.new_variant&.tax_category
                 else
                   item.try(:tax_category)
                 end

      category&.tax_code.presence
    end

    # @param owner [Spree::Cart, Spree::Order]
    # @param group [SpreeStripeTax::OriginGroups::Group]
    # @param tax_identifier [Spree::TaxIdentifier, nil]
    # @param tax_inclusive [Boolean] the provider resolves nil from the owner before this is built. A nil here is exclusive.
    # @param tax_date [Time, nil] the date whose rates apply; nil is today
    def initialize(owner:, group:, tax_identifier:, tax_inclusive:, tax_date:)
      @owner = owner
      @group = group
      @tax_identifier = tax_identifier
      @tax_inclusive = tax_inclusive
      @tax_date = tax_date || Time.current
    end

    # @return [Hash]
    def call
      products, fulfillments = group.items.partition { |portion| !portion.item.is_a?(Spree::Fulfillment) }

      {
        currency: owner.currency.to_s.downcase,
        customer_details: customer_details,
        tax_date: tax_date.to_time.to_i,
        line_items: lines_for(products),
        shipping_cost: shipping_cost(fulfillments),
        ship_from_details: ship_from_details
      }.compact
    end

    private

    attr_reader :owner, :group, :tax_identifier, :tax_inclusive, :tax_date

    def customer_details
      details = {
        address: stripe_address(owner.tax_address),
        address_source: self.class.address_source(owner)
      }
      tax_id = stripe_tax_id
      details[:tax_ids] = [tax_id] if tax_id
      # Stripe's customer-level override. Set only for the items this exemption covers.
      details[:taxability_override] = 'customer_exempt' if group.exempt
      details
    end

    # A kind Stripe does not publish is omitted. Sending it would refuse the
    # whole quote and block checkout.
    def stripe_tax_id
      return if tax_identifier.nil? || tax_identifier.value.blank?
      return unless SpreeStripeTax::TAX_ID_TYPES.include?(tax_identifier.kind)

      { type: tax_identifier.kind, value: tax_identifier.value }
    end

    # A line item shipped from two origins is in both calculations, each with
    # its own units and its share of the amount.
    def lines_for(portions)
      portions.map do |portion|
        entry = {
          amount: portion.minor,
          quantity: portion.quantity,
          reference: portion.item.prefixed_id,
          tax_behavior: tax_behavior
        }
        code = self.class.tax_code_for(portion.item)
        entry[:tax_code] = code if code
        entry
      end
    end

    def shipping_cost(portions)
      return if portions.empty?

      cost = { amount: portions.sum(&:minor), tax_behavior: tax_behavior }
      # OriginGroups keys every group by its shipments' tax code.
      code = self.class.tax_code_for(portions.first.item)
      cost[:tax_code] = code if code
      cost
    end

    # The provider has already refused an incomplete origin.
    def ship_from_details
      { address: stripe_address(group.origin) } if group.origin
    end

    def tax_behavior
      tax_inclusive ? 'inclusive' : 'exclusive'
    end

    def stripe_address(address)
      {
        line1: address.address1,
        line2: address.address2,
        city: address.city,
        state: address.state_code,
        postal_code: address.zipcode,
        # A stock location may store alpha-3. Stripe rejects anything but alpha-2.
        country: Spree::Country.by_iso(address.country_code)&.iso || address.country_code
      }.compact_blank
    end
  end
end
