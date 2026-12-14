module SpreeAvalara
  # The fingerprint of an estimate request. Avalara prices a whole document per
  # call while Spree re-estimates per item change, so several call sites in one
  # request would otherwise each pay a round trip inside the cart's own
  # transaction.
  #
  # Everything that can change the answer belongs in the key, including whether
  # the prices include tax: a market change that flips it has to bust the key
  # instead of serving a calculation stated the wrong way round.
  class EstimateCacheKey
    EXPIRES_IN = 5.minutes

    # @param owner [Spree::Cart, Spree::Order]
    # @param items [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee>]
    # @param integration [SpreeAvalara::Integration]
    # @param tax_identifier [Spree::TaxIdentifier, nil]
    # @param exemptions [Array<Spree::TaxExemption>]
    # @param tax_inclusive [Boolean]
    # @param company_code [String, nil] the Avalara company the estimate names;
    #   nil = resolved from the owner
    def initialize(owner:, items:, integration:, tax_identifier: nil, exemptions: [], tax_inclusive: false, company_code: nil)
      @owner = owner
      @items = items
      @integration = integration
      @company_code = company_code || SpreeAvalara.company_code(owner, integration)
      @tax_identifier = tax_identifier
      @exemptions = exemptions
      @tax_inclusive = tax_inclusive
    end

    # @return [String]
    def key
      [
        'spree_avalara/estimate',
        owner.class.name.demodulize.downcase,
        owner.id,
        Digest::SHA256.hexdigest(fingerprint.to_json)
      ].join('/')
    end

    private

    attr_reader :owner, :items, :integration, :tax_identifier, :exemptions, :tax_inclusive, :company_code

    def fingerprint
      {
        # The company as sent: a code added to a business entity changes it
        # without touching the integration or the market.
        integration: [integration.id, integration.updated_at.to_i, company_code],
        tax_address: address_fields(owner.tax_address),
        # Sent beside the tax address and checked by Avalara, which refuses a
        # document whose bill-to it cannot resolve.
        bill_address: address_fields(owner.bill_address),
        market: owner.market&.id,
        # Avalara applies the certificates it holds for this code, so a guest
        # signing in on the same cart can change the answer.
        customer: SpreeAvalara.customer_code(owner),
        tax_included: tax_inclusive,
        currency: owner.currency,
        identifier: tax_identifier && [tax_identifier.kind, tax_identifier.value],
        exemptions: exemptions.map(&:to_snapshot),
        items: items.map { |item| item_fingerprint(item) }
      }
    end

    def address_fields(address)
      return if address.nil?

      [address.address1, address.address2, address.city, address.state_code,
       address.country_code, address.zipcode]
    end

    # The tax code and origin are keyed as sent rather than by record id: editing
    # a category's code or a location's address in place keeps the id.
    def item_fingerprint(item)
      [
        item.prefixed_id,
        item.respond_to?(:quantity) ? item.quantity : 1,
        (item.respond_to?(:taxable_basis) ? item.taxable_basis : item.amount).to_s,
        ItemPresenter.new(item: item, owner: owner, tax_included: tax_inclusive).tax_code,
        origin(item),
        # A pickup's lines go to the counter, so choosing one changes the answer while the tax address stays.
        address_fields(owner.tax_address_for(item))
      ]
    end

    def origin(item)
      location = SpreeAvalara.origin_location(owner, item: item)
      location && [location.id, AddressPresenter.new(location).call]
    end
  end
end
