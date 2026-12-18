module SpreeStripeTax
  # One jurisdiction on one Stripe line, as attributes for Spree::TaxLine.
  class CalculationLine
    include ActiveModel::Model
    include ActiveModel::Attributes

    # Stripe's taxability_reason values that Spree already has a name for. A
    # partial or proportional rate is stored as the rate it is a portion of.
    MAPPED_REASONS = {
      'standard_rated' => 'standard_rated',
      'reduced_rated' => 'reduced_rated',
      'zero_rated' => 'zero_rated',
      'reverse_charge' => 'reverse_charge',
      'customer_exempt' => 'customer_exempt',
      'product_exempt' => 'product_exempt',
      'not_collecting' => 'not_collecting',
      'not_subject_to_tax' => 'not_subject_to_tax',
      'portion_standard_rated' => 'standard_rated',
      'proportionally_rated' => 'standard_rated',
      'portion_reduced_rated' => 'reduced_rated',
      'taxable_basis_reduced' => 'reduced_rated',
      'portion_product_exempt' => 'product_exempt',
      'product_exempt_holiday' => 'product_exempt',
      'excluded_territory' => 'not_subject_to_tax'
    }.freeze

    # Reasons indicating Stripe could not determine the tax.
    # Unknown reasons with zero tax are also refused to prevent
    # potential undercollection.
    REFUSED_REASONS = %w[not_supported jurisdiction_unsupported].freeze

    attribute :entry, default: -> { {} }
    attribute :currency, :string
    attribute :calculation_id, :string
    attribute :reference, :string
    attribute :tax_behavior, :string
    attribute :shipping, :boolean, default: false

    class << self
      # @param body [Hash] a Tax Calculation response, with line items expanded
      # @param currency [String]
      # @return [Array<SpreeStripeTax::CalculationLine>]
      def from_response(body, currency:)
        calculation_id = body['id']
        rows = Array(body.dig('line_items', 'data')).flat_map do |line|
          breakdowns(line).map do |entry|
            new(entry: entry, currency: currency, calculation_id: calculation_id,
                reference: line['reference'], tax_behavior: line['tax_behavior'])
          end
        end
        shipping = body['shipping_cost']
        return rows if shipping.blank?

        rows + breakdowns(shipping).map do |entry|
          new(entry: entry, currency: currency, calculation_id: calculation_id,
              reference: nil, tax_behavior: shipping['tax_behavior'], shipping: true)
        end
      end

      def breakdowns(line)
        Array(line['tax_breakdown'])
      end

      # @param owner [Spree::Cart, Spree::Order]
      # @return [Symbol] the TaxLine association that points at the owner
      def owner_key(owner)
        owner.is_a?(Spree::Order) ? :order : :cart
      end
    end

    def shipping?
      shipping
    end

    # @return [BigDecimal] tax Stripe computed for this jurisdiction
    def amount
      Spree::Money::Rounding.from_minor_units(amount_in_minor_units, currency)
    end

    def amount_in_minor_units
      entry['amount'].to_i
    end

    # @return [Boolean]
    def included?
      tax_behavior == 'inclusive'
    end

    # The item this line priced. An unmatched reference is a protocol
    # violation: Stripe answered about something that was not sent, and
    # dropping it would leave an item untaxed.
    #
    # @param items [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem>]
    # @return [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem]
    # @raise [Spree::Tax::CalculationRefused] when no item carries that prefixed id
    def matching_item(items)
      item = items.find { |candidate| candidate.prefixed_id.to_s == reference.to_s }
      return item if item

      raise Spree::Tax::CalculationRefused.new(
        "Stripe Tax returned #{reference.inspect}, which was not in the quote.",
        provider_key: SpreeStripeTax::PROVIDER_ID
      )
    end

    # @param item [Spree::LineItem, Spree::Fulfillment, Spree::Fee, Spree::ExchangeLineItem]
    # @param owner [Spree::Cart, Spree::Order]
    # @return [Hash] attributes for Spree::TaxLine.create!
    def to_tax_line_attributes(item:, owner:)
      {
        self.class.owner_key(owner) => owner,
        Spree::TaxLine.adjustable_key_for(item.class) => item.id,
        tax_rate_id: nil,
        amount: amount,
        rate: rate,
        label: label,
        included: included?,
        provider_id: SpreeStripeTax::PROVIDER_ID,
        taxability_reason: taxability_reason,
        country_code: country_code,
        state_code: state_code,
        data: { 'stripe_tax' => stripe_data }
      }
    end

    private

    def jurisdiction
      entry['jurisdiction'] || {}
    end

    def rate_details
      entry['tax_rate_details'] || {}
    end

    def rate
      (rate_details['percentage_decimal'].presence || 0).to_d / 100
    end

    def label
      jurisdiction['display_name'].presence || rate_details['display_name'].presence || 'Tax'
    end

    def country_code
      jurisdiction['country'].presence || rate_details['country'].presence
    end

    def state_code
      region = jurisdiction['state'].presence || rate_details['state'].presence
      return if region.nil? || country_code.blank?

      Spree::IsoData.subdivision_code(country_code, region)
    end

    def raw_reason
      entry['taxability_reason'].to_s
    end

    def taxability_reason
      return MAPPED_REASONS[raw_reason] if MAPPED_REASONS.key?(raw_reason)

      if REFUSED_REASONS.include?(raw_reason) || amount.zero?
        raise Spree::Tax::CalculationRefused.new(
          "Stripe Tax could not determine the tax (#{raw_reason.presence || 'unknown reason'}).",
          provider_key: SpreeStripeTax::PROVIDER_ID
        )
      end

      Rails.error.report(
        SpreeStripeTax::Error.new("Unmapped Stripe tax reason #{raw_reason}"),
        handled: true,
        source: 'spree_stripe_tax'
      )
      'standard_rated'
    end

    # The jurisdiction entry, plus the calculation it came from. County, city
    # and sourcing have no column, so the level and the source stay here.
    def stripe_data
      {
        'calculation_id' => calculation_id,
        'taxability_reason' => raw_reason,
        'jurisdiction_level' => jurisdiction['level'],
        'sourcing' => entry['sourcing'],
        'breakdown' => entry
      }
    end
  end
end
