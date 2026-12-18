module SpreeStripeTax
  # One checkout re-estimates on every change. Stripe bills each uncached call.
  # A key is one origin's calculation, so an unchanged warehouse is not quoted
  # again. The tax date is the store's day: checkout passes the current time,
  # and the entry expires in five minutes.
  class EstimateCacheKey
    EXPIRES_IN = 5.minutes

    # @param owner [Spree::Cart, Spree::Order]
    # @param group [SpreeStripeTax::OriginGroups::Group]
    # @param integration [SpreeStripeTax::Integration]
    # @param tax_identifier [Spree::TaxIdentifier, nil]
    # @param exemptions [Array<Spree::TaxExemption>]
    # @param tax_inclusive [Boolean]
    # @param tax_date [Time, nil] the date whose rates apply; nil is today
    def initialize(owner:, group:, integration:, tax_identifier:, exemptions:, tax_inclusive:, tax_date:)
      @owner = owner
      @group = group
      @integration = integration
      @tax_identifier = tax_identifier
      @exemptions = Array(exemptions)
      @tax_inclusive = tax_inclusive
      @tax_date = tax_date
    end

    # @return [String]
    def key
      ['spree_stripe_tax/estimate', owner.class.name.demodulize.downcase, owner.id,
       Digest::SHA256.hexdigest(fingerprint.to_json)].join('/')
    end

    private

    attr_reader :owner, :group, :integration, :tax_identifier, :exemptions, :tax_inclusive, :tax_date

    def fingerprint
      {
        integration: [integration.id, integration.updated_at.to_i],
        tax_date: tax_day,
        tax_address: address_fields(owner.tax_address),
        # The same street is taxed differently as a shipping address than as a billing one.
        address_source: CalculationPresenter.address_source(owner),
        ship_from: address_fields(group.origin),
        exempt: group.exempt,
        exemptions: exemptions.map(&:to_snapshot),
        market: owner.market&.id,
        currency: owner.currency,
        tax_inclusive: tax_inclusive,
        identifier: tax_identifier && [tax_identifier.kind, tax_identifier.value],
        items: products.map { |item| item_fingerprint(item) },
        shipping: shipping_fingerprint(fulfillments)
      }
    end

    # Groups cache entries by the store's day. Stripe applies the rates of the
    # destination's day to the exact instant the request sends; the day here
    # only stops a quote being reused across dates. Nil is now.
    def tax_day
      zone = Time.find_zone(owner.store&.preferred_timezone) || Time.zone

      (tax_date || Time.current).in_time_zone(zone).to_date.iso8601
    end

    def products
      group.items.reject { |portion| portion.item.is_a?(Spree::Fulfillment) }
    end

    def fulfillments
      group.items.select { |portion| portion.item.is_a?(Spree::Fulfillment) }
    end

    # Keyed as sent: a line item split across origins is one portion in each
    # group's key, and the tax code is read, not the category id, because
    # editing a code in place keeps the id. The origin is ship_from.
    def item_fingerprint(portion)
      [
        portion.item.prefixed_id,
        portion.quantity,
        portion.minor,
        CalculationPresenter.tax_code_for(portion.item)
      ]
    end

    # Checkout deletes the shipment and inserts a new one between its two
    # estimates. The key is the charge, the tax code and the product
    # portions above, not the fulfillment id.
    def shipping_fingerprint(fulfillments)
      return if fulfillments.empty?

      {
        amount: fulfillments.sum(&:minor),
        tax_code: fulfillments.map { |portion| CalculationPresenter.tax_code_for(portion.item) }.uniq.sort_by(&:to_s)
      }
    end

    def address_fields(address)
      return if address.nil?

      [address.address1, address.address2, address.city, address.state_code,
       address.country_code, address.zipcode]
    end
  end
end
