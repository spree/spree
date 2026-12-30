module Spree
  module TaxProvider
    # Computes tax directly from TaxRate configuration: rate × discounted
    # base, backed out of the price instead when the market's prices include
    # tax.
    # Rates are matched on where each item's tax is due (see
    # Spree::Purchase::Taxation#tax_address_for), each naming its own country
    # and optionally a state. Fees without a tax category are taxed with the
    # default tax category's rates — except customs duties, which +taxable_items+
    # withholds (see Spree::Purchase::Taxation).
    class Internal < Base
      # What a merchant sees when picking a market's tax engine: the class name
      # says nothing to someone who never read the code.
      def self.display_name
        I18n.t('spree.tax_providers.internal')
      end

      # Rates are configured per country or state with no local-tax breakdown, no buyer
      # registration handling, no distance-selling thresholds, and delivery taxed
      # at its own method's rate rather than apportioned across the rates of the
      # goods it carries. Declared so a merchant pairing this with a market is
      # told, rather than discovering it in a return.
      def self.unsupported_capabilities
        %i[us_local_tax reverse_charge oss_thresholds proportional_delivery_tax]
      end

      # +tax_date+ is accepted and ignored: TaxRate rows carry no validity
      # period, so there is only ever one version of the configuration to read.
      # +tax_identifier+ likewise — reverse charge is on the unsupported list,
      # so a buyer registration changes nothing here.
      def estimate(owner, items = nil, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil, context: {})
        tax_inclusive = owner.tax_inclusive? if tax_inclusive.nil?
        full_estimate = items.nil?
        items ||= owner.taxable_items + owner.untaxed_items
        # A duty this engine taxed before it was excluded — or through an
        # explicit item list — is never revisited by the per-item cleanup
        # below, since duties are absent from the default set. Left alone the
        # row would inflate the total for the life of the order.
        sweep_internal_duty_tax_lines(owner) if full_estimate
        return if items.empty?

        # taxable_item? reads every line's product.
        ActiveRecord::Associations::Preloader.new(records: items.grep(Spree::LineItem), associations: { variant: :product }).call

        items.group_by(&:class).each do |klass, group|
          # Replace-all set semantics per estimate: stale lines die with the
          # address/items change that triggered the re-estimate.
          Spree::TaxLine.where(Spree::TaxLine.adjustable_key_for(klass) => group.map(&:id)).delete_all
        end

        # An untaxed item still goes through, matched against no rate, so its
        # old rows are cleared above and its whole price is recorded as
        # pre-tax.
        destinations = owner.tax_destinations(items)
        rates = {}
        items.each do |item|
          destination = destinations[item]
          tax_item(owner, item, taxable_item?(item) ? rates_at(owner, destination, rates) : [], exemptions, tax_inclusive,
                   destination: destination)
        end
      end

      # Gives back each credited unit's share of the TaxLines the sale actually
      # charged (see Spree::TaxProvider::RecordedShare). TaxRate rows are not
      # versioned, so this engine can never recompute at a past date —
      # +tax_date+ is accepted and ignored, and the rows are the only record
      # of what the customer paid.
      def estimate_refund(order, items, amounts: nil, tax_date: nil)
        Spree::TaxProvider::RecordedShare.new(order: order, items: items, amounts: amounts).call
      end

      # Taxed like any line of the order, under the replacement's own category
      # and where the order's tax is due. +tax_date+ is ignored for the reason
      # given on #estimate.
      #
      # An exemption is read as it applied to the line being replaced: a
      # certificate's per-line carve-out names that line, and the exchange line
      # replacing it would otherwise match no carve-out and come out exempt.
      def estimate_replacement(order, items, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil)
        return if items.empty?

        tax_inclusive = order.tax_inclusive? if tax_inclusive.nil?
        Spree::TaxLine.charges.where(exchange_line_item_id: items.map(&:id)).delete_all

        destinations = order.tax_destinations(items)
        rates = {}
        items.each do |item|
          next unless item.credited_quantity.to_i.positive?
          next unless taxable_item?(item)

          destination = destinations[item]
          tax_item(order, item, rates_at(order, destination, rates), exemptions, tax_inclusive,
                   exemption_subject: item.line_item || item, destination: destination)
        end
      end

      # Reads the service rate off the same TaxRate configuration as everything
      # else, matched on where the invoiced business sits and taxed under the
      # store's default category — this engine has no separate notion of a
      # services category, and a marketplace commission is standard-rated
      # nearly everywhere. A commission is quoted net and its tax added on top,
      # whatever the store's markets do with their prices.
      #
      # Nil when the jurisdiction is unknown or configured with no matching
      # rate at all, so the caller falls back to its own default instead of
      # reading silence as "not taxed".
      def service_tax_rate(address:, store:)
        return nil if address&.country_code.blank?

        category = default_tax_category_for(store)
        return nil if category.nil?

        rates = Spree::TaxRate.for_store(store).
                for_jurisdiction(address.country_code, address.state_code).
                for_tax_category(category)
        return nil if rates.empty?

        rates.sum(:amount)
      end

      private

      # Scoped to this engine's own rows: a landed-cost provider writes the
      # import VAT that genuinely belongs on a duty, and clearing that would
      # be deleting another provider's work.
      def sweep_internal_duty_tax_lines(owner)
        duty_fee_ids = owner.fees.where(kind: 'duty').ids
        return if duty_fee_ids.empty?

        owner.tax_lines.where(fee_id: duty_fee_ids, provider_id: 'internal').delete_all
      end

      # With no destination yet, the owner's tax country stands in, which is
      # what lets a storefront show tax before the customer enters an address.
      def rates_at(owner, destination, memo)
        country_code = destination&.country_code.presence || owner.tax_country&.iso
        memo[[country_code, destination&.state_code]] ||=
          Spree::TaxRate.for_store(owner.store).for_jurisdiction(country_code, destination&.state_code).to_a
      end

      def tax_item(owner, item, rates, exemptions, tax_inclusive, destination:, exemption_subject: item)
        relevant_rates = rates.select { |rate| rate.tax_category_id == tax_category_id_for(item, owner) }

        # A matched rate always produces a row, zero-amount ones included:
        # a zero rate is a treatment ("this is zero-rated"), which reporting
        # and e-invoicing both need to see. No matched rate means no opinion,
        # and writes nothing.
        taxed = relevant_rates.map do |rate|
          jurisdiction = jurisdiction_for(rate, owner, destination)
          [rate, jurisdiction, exemption_for(exemption_subject, exemptions, jurisdiction)]
        end

        # An exempt item has no tax to back out of its price, so its whole
        # basis is pre-tax.
        exempt_rates = taxed.select { |_rate, _jurisdiction, exemption| exemption }.map(&:first)
        store_pre_tax_amount(item, relevant_rates - exempt_rates, tax_inclusive)

        taxed.each do |rate, jurisdiction, exemption|
          if exemption
            write_tax_line(owner, item, rate, 0, 'customer_exempt', jurisdiction, tax_inclusive,
                           data: exemption_data(exemption, exemption_subject))
          else
            write_tax_line(owner, item, rate, compute_tax(rate, item, relevant_rates, owner.currency, tax_inclusive),
                           reason_for(rate), jurisdiction, tax_inclusive)
          end
        end
      end

      def tax_category_id_for(item, owner)
        if item.respond_to?(:tax_category_id) && item.tax_category_id
          item.tax_category_id
        else
          default_tax_category_for(owner.store)&.id
        end
      end

      # The given store's default, not any store's: defaults are per store
      # since 6.0, and a foreign category id would match none of this store's
      # rates, silently leaving the item untaxed.
      #
      # Memoized per store rather than per owner, so one `estimate` over a
      # basket asks once. It buys nothing across calls — Purchase::Taxation
      # builds a fresh provider every time — which is why commission memoizes
      # its own answer rather than relying on this.
      def default_tax_category_for(store)
        @default_tax_categories ||= {}
        return @default_tax_categories[store.id] if @default_tax_categories.key?(store.id)

        @default_tax_categories[store.id] = Spree::TaxCategory.default(store)
      end

      def taxable_basis(item)
        item.respond_to?(:taxable_basis) ? item.taxable_basis : item.amount
      end

      # Rounded per line, half up, to the order's currency — the internal
      # provider's choice; other providers round as their jurisdictions require.
      def compute_tax(rate, item, relevant_rates, currency, tax_inclusive)
        basis = taxable_basis(item)

        tax = if tax_inclusive
                basis / (1 + relevant_rates.sum(&:amount)) * rate.amount
              else
                basis * rate.amount
              end
        Spree::Money::Rounding.to_currency(tax, currency)
      end

      # Pre-tax amounts are stored so refund and reporting code can weigh
      # discounted, tax-exclusive values later (see #4318).
      def store_pre_tax_amount(item, rates, tax_inclusive)
        return unless item.respond_to?(:pre_tax_amount)

        pre_tax_amount = taxable_basis(item)
        pre_tax_amount /= (1 + rates.sum(&:amount)) if tax_inclusive && rates.any?

        item.update_column(:pre_tax_amount, pre_tax_amount)
      end

      # Finer distinctions — a reduced rate, an exempt supply — are a matter of
      # rate configuration rather than something to infer from the number.
      def reason_for(rate)
        rate.amount.to_d.zero? ? 'zero_rated' : 'standard_rated'
      end

      # The jurisdiction that taxed the line, read off the rate that matched.
      # A rate covering every country falls back to the address, so the row can
      # still say where the sale was taxed.
      def jurisdiction_for(rate, owner, destination)
        {
          country_code: rate.country_code.presence || destination&.country_code.presence || owner.tax_country&.iso,
          state_code: rate.state_code.presence || destination&.state_code
        }
      end

      # The first exemption entry that claims both this item and the
      # jurisdiction being taxed. Multiple certificates mean multiple entries,
      # and one claim is enough.
      def exemption_for(item, exemptions, jurisdiction)
        Array(exemptions).find do |exemption|
          exemption.covers_item?(item) &&
            exemption.covers_jurisdiction?(jurisdiction[:country_code], jurisdiction[:state_code])
        end
      end

      # Keeps the claim with the row it produced: the invoice exemption code for
      # a genuinely exempt supply depends on which exemption applied, which the
      # reason alone cannot say.
      def exemption_data(exemption, item)
        reason_code = exemption.reason_code_for(item)

        {
          'exemption' => {
            'reason_code' => reason_code,
            # A per-line override names only a code, so the entry's name would
            # describe a different reason.
            'reason_name' => (exemption.reason_name if reason_code == exemption.reason_code),
            'certificate_number' => exemption.certificate_number
          }.compact
        }
      end

      def write_tax_line(owner, item, rate, amount, reason, jurisdiction, tax_inclusive, data: {})
        owner_key = owner.is_a?(Spree::Order) ? :order : :cart
        Spree::TaxLine.create!(
          {
            Spree::TaxLine.adjustable_key_for(item.class) => item.id,
            owner_key => owner,
            tax_rate: rate,
            amount: amount,
            rate: rate.amount,
            label: rate.adjustment_label(included: tax_inclusive),
            included: tax_inclusive,
            provider_id: 'internal',
            taxability_reason: reason,
            data: data
          }.merge(jurisdiction)
        )
      end
    end
  end
end
