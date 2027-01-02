module SpreeStripeTax
  # Quotes tax with Stripe Tax and writes Spree::TaxLine rows. It never records
  # the sale: commit, void and refund stay no-ops, and nothing calls
  # /v1/tax/transactions.
  class TaxProvider < Spree::TaxProvider::Base
    # The Stripe error type, not the class. The client has already translated
    # the SDK exception, and these two are the ones only the merchant can fix.
    MERCHANT_ERRORS = %w[Stripe::AuthenticationError Stripe::PermissionError].freeze

    # Stripe's tax codes change rarely, and a merchant types several searches
    # while classifying a category. The list has no search parameter, so the
    # whole download is what expires.
    TAX_CODES_EXPIRE_IN = 1.hour

    # Stripe's limit on line items per calculation.
    MAX_LINE_ITEMS = 100

    # Stripe prices US local tax, reverse charge with a buyer tax id, and tax
    # on shipping. Distance-selling thresholds come from the account's own
    # registrations, so there is nothing in this gem to warn a merchant about.
    def self.unsupported_capabilities
      []
    end

    def self.display_name
      'Stripe Tax'
    end

    # Selectable only while the store's Stripe Tax integration is connected.
    #
    # @see Spree::TaxProvider::Base.available_for_store?
    def self.available_for_store?(store)
      Integration.active_for(store).present?
    end

    # @see Spree::TaxProvider::Base.setup_issues
    def self.setup_issues(store)
      [origin_issue(store)].compact
    end

    # No location leaves the quote on the origin configured in Stripe. A
    # location without a full address cannot: the quote refuses, because
    # leaving it out would tax the sale from Stripe's origin instead. A
    # seller's location ships orders too, so its address is checked as well.
    def self.origin_issue(store)
      origins = possible_origins(store)
      return issue('origin_missing') if origins.empty?

      incomplete = (origins + store.stock_locations.active.to_a).uniq.reject { |location| SpreeStripeTax.complete_address?(location) }
      return if incomplete.empty?

      issue('origin_address_incomplete', count: incomplete.size, locations: incomplete.map(&:name).to_sentence)
    end
    private_class_method :origin_issue

    def self.issue(key, **interpolations)
      scope = "spree.integrations.stripe_tax.setup_issues.#{key}"
      {
        key: key,
        label: I18n.t("#{scope}.label", **interpolations),
        description: I18n.t("#{scope}.description", **interpolations)
      }
    end
    private_class_method :issue

    # The active first-party locations, and the one a cart without a
    # fulfillment falls back to even when it is inactive.
    def self.possible_origins(store)
      (store.stock_locations.first_party.active.to_a + [SpreeStripeTax.fallback_origin(store)]).compact.uniq
    end
    private_class_method :possible_origins

    # Stripe's tax codes matching the query, for the tax category form. The
    # list endpoint has no search parameter, so every code is cached and
    # filtered here. Nothing is listed with nothing connected.
    #
    # @see Spree::TaxProvider::Base.tax_codes
    def self.tax_codes(store, query:)
      integration = Integration.active_for(store)
      return [] if integration.nil?

      tax_codes = Rails.cache.fetch(['spree_stripe_tax/tax_codes', integration.cache_key_with_version], expires_in: TAX_CODES_EXPIRE_IN) do
        integration.client.list_tax_codes.map do |record|
          # The name is the label. The description is searched too, and shown
          # only when Stripe sent no name.
          {
            code: record['id'],
            name: record['name'].to_s,
            description: record['description'].to_s
          }
        end
      end
      search_term = query.to_s.strip.downcase
      matches = tax_codes.select do |entry|
        search_term.blank? || [entry[:code], entry[:name], entry[:description]].any? { |value| value.downcase.include?(search_term) }
      end
      matches.map { |entry| { code: entry[:code], description: entry[:name].presence || entry[:description].presence } }
    rescue SpreeStripeTax::RequestError => error
      raise failure_for(error)
    end

    # Which of core's two failures a Stripe error is.
    #
    # No status means nothing was answered, except InvalidRequestError, which
    # names the bad field even when the status was not copied onto the object.
    # A 5xx, a timeout, a rate limit, or a key the merchant has to fix is an
    # outage. The message for a bad key quotes part of the key, so that path
    # is reported and the customer is asked to try again.
    #
    # Anything else is Stripe saying no to this request. An address names
    # shipping or billing. A tax code is the merchant's, so the shopper does
    # not see Stripe's code or its docs link.
    #
    # @param error [SpreeStripeTax::RequestError]
    # @param owner [Spree::Cart, Spree::Order, nil]
    # @return [Spree::Tax::ProviderError]
    def self.failure_for(error, owner = nil)
      if merchant_error?(error)
        Rails.error.report(error, handled: true, context: { store_id: owner&.store_id }, source: 'spree_stripe_tax')
      end
      return Spree::Tax::ProviderUnavailable.new(error.message, provider_key: SpreeStripeTax::PROVIDER_ID) if outage?(error)

      Spree::Tax::CalculationRefused.new(customer_message(error, owner), provider_key: SpreeStripeTax::PROVIDER_ID)
    end

    def self.merchant_error?(error)
      MERCHANT_ERRORS.include?(error.details.is_a?(Hash) ? error.details['type'].to_s : '')
    end

    def self.outage?(error)
      status = error.status
      type = error.details.is_a?(Hash) ? error.details['type'].to_s : ''
      merchant_error?(error) || %w[Stripe::APIConnectionError Stripe::RateLimitError].include?(type) ||
        status.to_i >= 500 || (status.nil? && type != 'Stripe::InvalidRequestError')
    end

    def self.customer_message(error, owner)
      param = (error.details.is_a?(Hash) ? error.details['param'] : nil).to_s
      return I18n.t('spree.integrations.stripe_tax.errors.tax_code_refused') if param.include?('tax_code')
      return error.message unless param.include?('customer_details') && param.include?('address')
      return error.message if owner.nil?

      slot = CalculationPresenter.address_source(owner) == 'shipping' ? :shipping_address : :billing_address
      I18n.t('spree.integrations.stripe_tax.errors.address_refused',
             address: I18n.t("spree.integrations.stripe_tax.errors.addresses.#{slot}"),
             message: error.message)
    end
    private_class_method :merchant_error?, :outage?, :customer_message

    # Fails closed when Stripe refuses or cannot be reached, or when the
    # integration was disconnected while a market still points here, because
    # a silent zero under-collects.
    #
    # One calculation carries one origin and one exemption answer, so a cart or
    # draft ignores the items subset and is quoted whole, once per group. A
    # placed order quotes only the items given: credits point at its other rows.
    #
    # @see Spree::TaxProvider::Base#estimate
    def estimate(owner, items = nil, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil, context: {})
      quote(owner, (items if owner.completed?), tax_date:, tax_identifier:, exemptions:, tax_inclusive:)
    end

    # Nothing is filed when the order is placed. The tax rows are the record,
    # and this gem never calls Stripe's tax transaction API.
    #
    # @param _order [Spree::Order]
    # @return [void]
    def commit(_order); end

    # Nothing was filed, so a cancellation has no Stripe document to reverse.
    #
    # @param _order [Spree::Order]
    # @return [void]
    def void(_order); end

    # Gives back the tax the sale charged on the credited units, read off the
    # sale's own rows. Stripe is not asked: a fresh calculation would price the
    # credit at today's rates.
    #
    # @see Spree::TaxProvider::Base#estimate_refund
    def estimate_refund(order, items, amounts: nil, tax_date: nil)
      Spree::TaxProvider::RecordedShare.new(order: order, items: items, amounts: amounts).call
    end

    # Quotes an exchange's replacement for the units that ship, and writes the
    # tax as charge rows on those lines. The original sale and the credit rows
    # stay. Fails closed like +estimate+, a disconnected integration included.
    #
    # @see Spree::TaxProvider::Base#estimate_replacement
    def estimate_replacement(order, items, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil)
      items = Array(items)
      return if items.empty?

      shipped = items.select { |item| item.credited_quantity.to_i.positive? && taxable_item?(item) }
      if shipped.empty?
        sweep_replacement!(items)
        return
      end

      quoted, = quotation(order, shipped, tax_date:, tax_identifier:, exemptions:, tax_inclusive:)
      if quoted.nil?
        sweep_replacement!(items)
        return
      end

      lines = quoted.flat_map do |group, body|
        refuse_unanswered!(group, body)
        # shortcut: replacement quotes have no shipment, so a shipping line has nothing to match.
        CalculationLine.from_response(body, currency: order.currency).reject(&:shipping?)
      end

      ApplicationRecord.transaction do
        sweep_replacement!(items)
        lines.each do |line|
          Spree::TaxLine.create!(line.to_tax_line_attributes(item: line.matching_item(shipped), owner: order))
        end
      end
    rescue SpreeStripeTax::RequestError => error
      raise self.class.failure_for(error, order)
    end

    # A replacement is quoted by #estimate_replacement and never filed. A
    # replay of fulfillment has no Stripe document to adjust.
    #
    # @param _order [Spree::Order]
    # @param _items [Array<Spree::ExchangeLineItem>]
    # @return [void]
    def commit_replacement(_order, _items); end

    # Nothing was filed, so a return has no Stripe document to credit. The
    # customer is repaid from the tax rows the sale already wrote.
    #
    # @param _order [Spree::Order]
    # @param _return_items [Array<Spree::ReturnLineItem, Spree::ClaimLineItem, Spree::ExchangeLineItem>]
    # @param amount [BigDecimal, nil]
    # @param tax_date [Time, nil]
    # @return [void]
    def refund(_order, _return_items, amount: nil, tax_date: nil); end

    private

    # The rows are replaced only after every call has succeeded, so a failure
    # leaves the previous tax in place.
    #
    # @param only [Array, nil] the items to quote and replace; nil is every item
    def quote(owner, only, tax_date:, tax_identifier:, exemptions:, tax_inclusive:)
      items = quotable_items(owner)
      untaxed = owner.untaxed_items
      if only
        items &= only
        untaxed &= only
      end

      quoted, exempt_shipping, tax_inclusive = quotation(owner, items, tax_date:, tax_identifier:, exemptions:, tax_inclusive:)
      if quoted.nil?
        sweep!(owner, only)
        reset_pre_tax_amounts(items + untaxed)
        return
      end

      ApplicationRecord.transaction do
        sweep!(owner, only)
        written = quoted.flat_map { |group, body| write_group(owner, group, body) }
        written += exempt_shipping.flat_map { |group| record_exempt_shipping(owner, group, tax_inclusive) }
        store_pre_tax_amounts(items, written)
        reset_pre_tax_amounts(untaxed)
      end
    rescue SpreeStripeTax::RequestError => error
      raise self.class.failure_for(error, owner)
    end

    # One call per origin and exemption group. Nil when there is nothing to
    # price, so the caller can drop the rows it owns.
    def quotation(owner, items, tax_date:, tax_identifier:, exemptions:, tax_inclusive:)
      integration = Integration.active_for(owner.store)
      tax_inclusive = owner.tax_inclusive? if tax_inclusive.nil?
      groups = OriginGroups.new(owner: owner, items: items, exemptions: exemptions).call
      return if groups.empty? || owner.tax_address.nil?

      refuse_disconnected!(owner) if integration.nil?

      # A group whose amounts are all zero is not sent. A free product beside
      # paid shipping still is, because that shipping can be taxable.
      exempt_shipping, quotable = groups.partition { |group| exempt_shipping?(group) }
      quotable = quotable.reject { |group| group.items.sum(&:minor).zero? }
      quotable.each { |group| refuse_unquotable!(group) }
      quoted = quotable.map do |group|
        [group, fetch(owner, group, integration, tax_date, tax_identifier, exemptions, tax_inclusive)]
      end
      [quoted, exempt_shipping, tax_inclusive]
    end

    # The previous rows stay: checkout stops, so they are never charged.
    # Checkout reports the error.
    def refuse_disconnected!(owner)
      raise Spree::Tax::ProviderUnavailable.new(
        "Store #{owner.store_id.inspect} calculates tax through Stripe Tax, but no integration is connected",
        provider_key: SpreeStripeTax::PROVIDER_ID
      )
    end

    # A gift card is not a taxable supply, so it is not quoted. A shipment whose
    # units are already gone is left over from a removal and is not quoted.
    def quotable_items(owner)
      owner.taxable_items.reject { |item| stale_shipment?(item) }
    end

    def stale_shipment?(item)
      item.is_a?(Spree::Fulfillment) && (item.canceled? || item.fulfillment_items.none?)
    end

    def exempt_shipping?(group)
      group.exempt && group.shipping_only?
    end

    # Checked for every group before the first call, because Stripe bills
    # each one. A partial origin left out would be quoted from the account's
    # head office. Stripe cannot price shipping with no product beside it. A
    # larger group is refused, not split: Stripe prices shipping from the
    # lines in the same calculation.
    def refuse_unquotable!(group)
      origin = group.origin
      if origin && !SpreeStripeTax.complete_address?(origin)
        refuse!(I18n.t('spree.integrations.stripe_tax.setup_issues.origin_address_incomplete.label', count: 1, locations: origin.name))
      end
      refuse!(I18n.t('spree.integrations.stripe_tax.errors.shipping_unpriced')) if group.shipping_only?
      return if group.records.count { |item| !item.is_a?(Spree::Fulfillment) } <= MAX_LINE_ITEMS

      refuse!(I18n.t('spree.integrations.stripe_tax.errors.too_many_items', count: MAX_LINE_ITEMS))
    end

    def refuse!(message)
      raise Spree::Tax::CalculationRefused.new(message, provider_key: SpreeStripeTax::PROVIDER_ID)
    end

    def record_exempt_shipping(owner, group, tax_inclusive)
      address = owner.tax_address
      group.records.map do |item|
        Spree::TaxLine.create!(
          CalculationLine.owner_key(owner) => owner,
          fulfillment_id: item.id,
          amount: 0,
          rate: 0,
          label: 'Exempt',
          included: tax_inclusive,
          provider_id: SpreeStripeTax::PROVIDER_ID,
          taxability_reason: 'customer_exempt',
          country_code: address&.country_code,
          state_code: address&.state_code
        )
        [item, tax_inclusive, 0]
      end
    end

    def sweep!(owner, only)
      rows = owner.tax_lines.where(provider_id: SpreeStripeTax::PROVIDER_ID)
      return rows.delete_all if only.nil?

      only.each { |item| rows.where(Spree::TaxLine.adjustable_key_for(item.class) => item.id).delete_all }
    end

    # Replace-all: core sums every charge, so an earlier engine's rows would be charged again.
    def sweep_replacement!(items)
      Spree::TaxLine.charges.where(exchange_line_item_id: Array(items).map(&:id)).delete_all
    end

    def fetch(owner, group, integration, tax_date, tax_identifier, exemptions, tax_inclusive)
      cache_key = EstimateCacheKey.new(
        owner: owner, group: group, integration: integration,
        tax_identifier: tax_identifier, exemptions: exemptions, tax_inclusive: tax_inclusive,
        tax_date: tax_date
      )
      Rails.cache.fetch(cache_key.key, expires_in: EstimateCacheKey::EXPIRES_IN) do
        integration.client.create_calculation(
          CalculationPresenter.new(
            owner: owner, group: group, tax_identifier: tax_identifier,
            tax_inclusive: tax_inclusive, tax_date: tax_date
          ).call
        )
      end
    end

    # A line item split across origins gets rows from each calculation. Its
    # tax is their sum.
    def write_group(owner, group, body)
      refuse_unanswered!(group, body)
      lines = CalculationLine.from_response(body, currency: owner.currency)
      product_lines, shipping_lines = lines.partition { |line| !line.shipping? }
      written = product_lines.map do |line|
        item = line.matching_item(group.records)
        Spree::TaxLine.create!(line.to_tax_line_attributes(item: item, owner: owner))
        [item, line.included?, line.amount]
      end
      fulfillments = group.records.select { |item| item.is_a?(Spree::Fulfillment) }
      written + write_shipping(owner, fulfillments, shipping_lines)
    end

    # Every product sent needs a line back, and a shipping charge needs its
    # answer. Writing the rest would leave what is missing untaxed.
    def refuse_unanswered!(group, body)
      answered = Array(body.dig('line_items', 'data')).map { |line| line['reference'].to_s }
      products, fulfillments = group.records.partition { |item| !item.is_a?(Spree::Fulfillment) }
      missing = products.map { |item| item.prefixed_id.to_s } - answered
      missing << 'shipping' if fulfillments.any? && body['shipping_cost'].blank?
      return if missing.empty?

      refuse!("Stripe Tax returned no answer for #{missing.to_sentence}, which was in the quote.")
    end

    # Stripe returns one shipping tax for the group. The fulfillments in that
    # group share it by their discounted amounts.
    def write_shipping(owner, fulfillments, rows)
      return [] if fulfillments.empty? || rows.empty?

      currency = owner.currency
      weights = fulfillments.map { |item| Spree::Money::Rounding.to_minor_units(CalculationPresenter.basis_for(item), currency) }
      rows.flat_map do |row|
        shares = shipping_shares(row.amount_in_minor_units, weights)
        fulfillments.zip(shares).map do |item, share|
          attributes = row.to_tax_line_attributes(item: item, owner: owner)
          share_amount = Spree::Money::Rounding.from_minor_units(share, currency)
          Spree::TaxLine.create!(attributes.merge(amount: share_amount))
          [item, row.included?, share_amount]
        end
      end
    end

    # A zero basis cannot weight the split, so the first fulfillment keeps it.
    def shipping_shares(cents, weights)
      return Array.new(weights.size) { |index| index.zero? ? cents : 0 } if weights.sum.zero?

      Spree::Adjusters::LargestRemainder.largest_remainder_shares(cents, weights)
    end

    # Nothing was priced on these, so each is worth its whole basis.
    def reset_pre_tax_amounts(items)
      items.each do |item|
        next unless item.respond_to?(:pre_tax_amount)

        item.update_column(:pre_tax_amount, CalculationPresenter.basis_for(item))
      end
    end

    # Inclusive tax comes off the basis. Exclusive tax leaves it unchanged.
    def store_pre_tax_amounts(items, written)
      included = Hash.new(0)
      written.each { |item, included_tax, amount| included[item] += amount if included_tax }

      items.each do |item|
        next unless item.respond_to?(:pre_tax_amount)

        item.update_column(:pre_tax_amount, CalculationPresenter.basis_for(item) - included[item])
      end
    end
  end
end
