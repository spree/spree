module SpreeAvalara
  # Computes tax through Avalara AvaTax. The only sanctioned writer of this
  # gem's Spree::TaxLine rows.
  #
  # Avalara prices a whole document per call, so +estimate+ ignores the +items+
  # subset it is handed and always sends the whole owner, rewriting every row it
  # owns. That is legitimate under the contract — a provider may rewrite beyond
  # the subset provided it rewrites everything it deletes — and the response
  # cache is what keeps the single-item call sites affordable.
  class TaxProvider < Spree::TaxProvider::Base
    # Answers that name a temporary condition rather than a problem with the
    # request: rate limiting and a timeout Avalara reported itself. They arrive
    # as 4xx, but telling a shopper their address is wrong when the next attempt
    # would have worked is the wrong end of the contract.
    RETRYABLE_STATUSES = [408, 429].freeze

    # How a refusal's `refersTo` ("Addresses[2]") numbers the document's addresses:
    # each distinct one once, in this order whatever the request's, before any
    # origin a line adds — verified against the sandbox.
    ADDRESS_ORDER = %w[shipFrom shipTo billTo].freeze

    # The addresses a customer can correct; the origin is the merchant's.
    CUSTOMER_ADDRESSES = { 'shipTo' => :shipping_address, 'billTo' => :billing_address }.freeze

    # Avalara's tax code catalogue changes rarely, and a merchant types several
    # searches in a row while classifying a category.
    TAX_CODES_EXPIRE_IN = 1.hour

    # AvaTax handles US local tax, reverse charge and proportional delivery tax
    # natively. EU one-stop-shop thresholds depend on the merchant's own Avalara
    # company profile rather than on this gem, so there is nothing here to warn
    # a merchant about.
    def self.unsupported_capabilities
      []
    end

    def self.display_name
      'Avalara AvaTax'
    end

    # Selectable only while the store's Avalara integration is connected and
    # active; until then the admin offers to connect it instead.
    #
    # @see Spree::TaxProvider::Base.available_for_store?
    def self.available_for_store?(store)
      Integration.active_for(store).present?
    end

    # @see Spree::TaxProvider::Base.setup_issues
    def self.setup_issues(store)
      [origin_issue(store), company_code_issue(store)].compact
    end

    # A location orders ship from without a full address reaches Avalara as an
    # incomplete ship-from, and the shopper is told "The address value was
    # incomplete", which only the merchant can fix.
    def self.origin_issue(store)
      origins = possible_origins(store)
      # Avalara refuses a document with no origin, which a cart has before
      # delivery is chosen when the store owns no location to fall back to.
      return origin_missing_issue if origins.empty?

      incomplete = origins.reject { |location| complete_origin?(location) }
      return if incomplete.empty?

      scope = 'spree.integrations.avalara.setup_issues.origin_address_incomplete'
      names = incomplete.map(&:name)
      {
        key: 'origin_address_incomplete',
        label: I18n.t("#{scope}.label", count: names.size, locations: names.to_sentence),
        description: I18n.t("#{scope}.description"),
        highlights: names
      }
    end
    private_class_method :origin_issue

    # A store that sells as one company reports every sale under the
    # integration's company code. Once it sells as several, a market taxed
    # here whose business entity records no code of its own is still reported
    # under that one, which may be another company's books.
    def self.company_code_issue(store)
      entity_ids = store.business_entities.ids
      return if entity_ids.size < 2

      with_code = Spree::ExternalReference.for_system(SpreeAvalara::PROVIDER_ID).
                  where(resource_type: Spree::BusinessEntity.polymorphic_name, resource_id: entity_ids).pluck(:resource_id)
      default_id = store.default_business_entity&.id
      names = store.markets.select { |market| taxed_here?(market) && with_code.exclude?(market.business_entity_id || default_id) }.
              map(&:name).sort
      return if names.empty?

      scope = 'spree.integrations.avalara.setup_issues.company_code_missing'
      {
        key: 'company_code_missing',
        label: I18n.t("#{scope}.label", count: names.size, markets: names.to_sentence),
        description: I18n.t("#{scope}.description"),
        highlights: names,
        # Tax is still calculated, under the integration's company.
        blocking: false
      }
    end
    private_class_method :company_code_issue

    def self.taxed_here?(market)
      (market.tax_provider.presence || Spree.default_tax_provider.to_s) == name
    end
    private_class_method :taxed_here?

    def self.origin_missing_issue
      scope = 'spree.integrations.avalara.setup_issues.origin_missing'
      { key: 'origin_missing', label: I18n.t("#{scope}.label"), description: I18n.t("#{scope}.description") }
    end
    private_class_method :origin_missing_issue

    # The active first-party locations, and the one a cart without a
    # fulfillment falls back to even when it is inactive.
    def self.possible_origins(store)
      (store.stock_locations.first_party.active.to_a + [SpreeAvalara.fallback_origin(store)]).compact.uniq.sort_by(&:name)
    end
    private_class_method :possible_origins

    # Street, city and a country Spree knows always; a postal code and a state
    # code where the country's addresses carry them. Only the state code is
    # checked, because it is what reaches Avalara as the region.
    def self.complete_origin?(location)
      return false if [location.address1, location.city, location.country_code].any?(&:blank?)

      country = Spree::Country.by_iso(location.country_code)
      return false if country.nil?
      return false if location.zipcode.blank? && country.zipcode_required?

      location.state_code.present? || !country.states_required?
    end
    private_class_method :complete_origin?

    # AvaTax decides an exemption by its entity use code, so these are the
    # codes a merchant's exemption reasons should store.
    def self.exemption_reason_codes
      EntityUseCodes::ALL
    end

    # Avalara's own tax codes matching the query, for the tax category form.
    # Nothing is searched with nothing connected.
    #
    # @see Spree::TaxProvider::Base.tax_codes
    def self.tax_codes(store, query:)
      integration = Integration.active_for(store)
      return [] if integration.nil?

      # Keyed on the limit too: an answer cut to a smaller page is not the answer
      # to the same search under a larger one.
      Rails.cache.fetch(['spree_avalara/tax_codes', integration.preferred_endpoint,
                         SpreeAvalara::Client::TAX_CODE_SEARCH_LIMIT, query.downcase],
                        expires_in: TAX_CODES_EXPIRE_IN) do
        integration.client.list_tax_codes(query).map do |record|
          { code: record['taxCode'], description: record['description'] }
        end
      end
    rescue SpreeAvalara::Error => error
      raise tax_failure(error)
    end

    # Which of core's two failures an AvaTax error is, decided by whether
    # Avalara answered at all.
    #
    # No status means nothing was answered — the network, or a timeout — and a
    # later attempt may well succeed. A 5xx is the same shape: Avalara's own
    # fault, not the request's.
    #
    # Anything else is Avalara saying no to this particular request: an address
    # it will not accept, a company code that does not exist. The service is
    # working and retrying is pointless, so the caller must be able to tell the
    # customer what was wrong instead of asking them to try again. Avalara's own
    # message is carried across, because it names the problem better than
    # anything this gem could invent.
    #
    # @param error [SpreeAvalara::Error]
    # @param owner [Spree::Cart, Spree::Order, nil] the sale the refused request priced
    # @return [Spree::Tax::ProviderError]
    def self.tax_failure(error, owner = nil)
      # A protocol violation carries no status at all, and lands as unavailable:
      # the sale is refused either way, and telling a customer to correct an
      # address when the response shape was wrong would send them nowhere.
      status = error.try(:status).to_i
      unavailable = error.try(:status).nil? || status >= 500 || RETRYABLE_STATUSES.include?(status)

      return Spree::Tax::ProviderUnavailable.new(error.message, provider_key: SpreeAvalara::PROVIDER_ID) if unavailable

      Spree::Tax::CalculationRefused.new(refused_address_message(error, owner), provider_key: SpreeAvalara::PROVIDER_ID)
    end

    # Avalara's message alone does not say which of the customer's two addresses to correct.
    def self.refused_address_message(error, owner)
      address = refused_address(error, owner)
      return error.message if address.nil?

      I18n.t('spree.integrations.avalara.errors.address_refused',
             address: I18n.t("spree.integrations.avalara.errors.addresses.#{address}"),
             message: error.message)
    end

    def self.refused_address(error, owner)
      details = error.try(:details)
      addresses = refused_request_addresses(error)
      return if !details.is_a?(Hash) || addresses.blank?

      index = Array(details['details']).filter_map do |entry|
        entry['refersTo'].to_s[/\AAddresses\[(\d+)\]/, 1] if entry.is_a?(Hash)
      end.first
      return if index.nil?

      refused = ADDRESS_ORDER.filter_map { |name| addresses[name].presence }.uniq[index.to_i]
      return if refused.nil?

      slot = ADDRESS_ORDER.find { |name| addresses[name] == refused }
      # shipTo carries the counter when every line is collected there, which the customer cannot correct.
      return if slot == 'shipTo' && owner && collection_address?(owner, refused)
      # shipTo carries the tax address, which is the bill address when the store taxes by it.
      return :billing_address if slot == 'shipTo' && owner && owner.tax_address != owner.ship_address

      CUSTOMER_ADDRESSES[slot]
    end

    def self.collection_address?(owner, sent)
      sent = sent.to_h.symbolize_keys
      owner.fulfillments.filter_map(&:pickup_address).any? { |address| AddressPresenter.new(address).call == sent }
    end

    # A filing nests its transaction one level down.
    def self.refused_request_addresses(error)
      request = error.try(:request)
      return unless request.is_a?(Hash)

      request = request.with_indifferent_access
      (request[:addresses] || request.dig(:createTransactionModel, :addresses))&.with_indifferent_access
    end
    private_class_method :refused_address_message, :refused_address, :collection_address?, :refused_request_addresses

    # Fails closed on a service failure — an Avalara that refuses or cannot be
    # reached raises, because silently under-collecting is a liability the
    # merchant discovers in a filing.
    #
    # Being *disconnected* is different, and deliberately not a failure. An
    # integration is an operational toggle: a merchant connects providers at
    # different stages, deactivates one to change credentials, activates it
    # again. None of that may decide whether a customer can add to their cart or
    # place an order, so an unconnected provider simply has no opinion and writes
    # no rows.
    #
    # @see Spree::TaxProvider::Base#estimate
    def estimate(owner, items = nil, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil, context: {})
      integration = Integration.active_for(owner.store)
      taxable = owner.taxable_items

      # Nothing to price: no items, nowhere to ship, or nothing connected to ask.
      # The stale rows go and nothing replaces them — each item is worth its whole
      # basis again, which is what Internal does when no rate matches.
      if integration.nil? || taxable.empty? || taxable.any? { |item| owner.tax_address_for(item).nil? }
        report_disconnected(owner) if integration.nil?
        sweep!(owner)
        (taxable + owner.untaxed_items).each { |item| reset_pre_tax_amount(item) }
        return
      end

      tax_inclusive = owner.tax_inclusive? if tax_inclusive.nil?
      body = fetch(owner, taxable, integration, tax_date, tax_identifier, exemptions, tax_inclusive)
      lines = TransactionLine.from_response(
        body, context: response_context(owner, taxable, tax_identifier, exemptions)
      )

      ApplicationRecord.transaction do
        sweep!(owner)
        write_lines(owner, taxable, lines)
        owner.untaxed_items.each { |item| reset_pre_tax_amount(item) }
      end
    rescue SpreeAvalara::Error => error
      # The whole family, not just a refused request: reading the response back
      # raises on a line we never sent or an item we cannot tax, and those left
      # unmapped escaped as a 500 — the failure this contract exists to remove.
      raise tax_failure(error, owner)
    end

    # Files the sale with Avalara once it is placed.
    #
    # Idempotent, because completion is replayable: a crash between the order
    # commit and the cart stamp leaves Carts::Complete to re-run its finalize
    # phase. create_or_adjust_transaction keyed on the order number adjusts the
    # document rather than filing a second one, and a duplicate refusal counts
    # as the success it describes.
    #
    # @param order [Spree::Order]
    # @return [void]
    def commit(order)
      # Recorded even when another system files the sale, because an
      # exchange's replacement is still quoted here, under the same company.
      active = Integration.active_for(order.store)
      record_company(order, active) if active

      integration = filing_integration(order)
      return if integration.nil?

      body = integration.client.create_or_adjust_transaction(
        createTransactionModel: TransactionPresenter.new(
          owner: order, integration: integration, items: order.taxable_items,
          type: 'SalesInvoice', code: order.number,
          commit: integration.commits_documents?,
          tax_date: order.completed_at,
          # The order's frozen snapshot, not a fresh resolution: what was
          # filed has to match what was charged.
          tax_identifier: order.resolved_tax_identifier,
          exemptions: order.usable_exemptions
        ).call
      )

      stamp(order, SpreeAvalara::TRANSACTION_ID_KEY => body['id'].to_s) if body['id'].present?
    rescue SpreeAvalara::RequestError => error
      raise tax_failure(error, order) unless integration.client.duplicate_document_error?(error)
    end

    # Reverses the filed document when the order is cancelled.
    #
    # @param order [Spree::Order]
    # @return [void]
    def void(order)
      # Nothing was ever filed through an integration that is not connected, so
      # there is nothing to reverse and nothing to report. Unlike estimate, this
      # does not fail closed: refusing to cancel an order because a tax service
      # is unreachable helps nobody.
      integration = filing_integration(order, report_missing: false)
      return if integration.nil?

      integration.client.void_transaction(order.number, company_code: SpreeAvalara.company_code(order, integration))
    rescue SpreeAvalara::RequestError => error
      raise tax_failure(error, order) unless integration.client.already_voided_error?(error)
    end

    # Gives back exactly the tax the sale charged on the credited units, read
    # off the sale's own rows rather than quoted again: the customer is owed
    # what they paid, and Avalara would price the credit at today's rates and
    # the list price. Needs no connected integration, since nothing is asked.
    #
    # @see Spree::TaxProvider::Base#estimate_refund
    def estimate_refund(order, items, amounts: nil, tax_date: nil)
      Spree::TaxProvider::RecordedShare.new(order: order, items: items, amounts: amounts).call
    end

    # Quotes an exchange's replacement as a new sale and writes its tax as
    # charge rows on the exchange lines. Fails closed like +estimate+; with
    # nothing connected it has no opinion and writes no rows.
    #
    # @see Spree::TaxProvider::Base#estimate_replacement
    def estimate_replacement(order, items, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil)
      items = Array(items)
      return if items.empty?

      integration = Integration.active_for(order.store)
      shipped = items.select { |item| item.credited_quantity.to_i.positive? }

      if integration.nil? || shipped.empty? || shipped.any? { |item| order.tax_address_for(item).nil? }
        report_disconnected(order) if integration.nil?
        sweep_replacement!(items)
        return
      end

      body = integration.client.create_transaction(
        TransactionPresenter.new(
          owner: order, integration: integration, items: shipped, type: 'SalesOrder',
          tax_date: tax_date, tax_identifier: tax_identifier, exemptions: exemptions,
          tax_inclusive: tax_inclusive
        ).call
      )
      lines = TransactionLine.from_response(
        body, context: response_context(order, shipped, tax_identifier, exemptions)
      )

      ApplicationRecord.transaction do
        sweep_replacement!(items)
        lines.each do |line|
          Spree::TaxLine.create!(line.to_tax_line_attributes(item: line.matching_item(shipped), owner: order))
        end
      end
    rescue SpreeAvalara::Error => error
      raise tax_failure(error, order)
    end

    # Files an exchange's replacement as a sale of its own once it ships,
    # keyed to the exchange so a replay adjusts one document. Its credit is a
    # separate ReturnInvoice (see #refund), so the two carry different codes.
    #
    # @see Spree::TaxProvider::Base#commit_replacement
    def commit_replacement(order, items)
      shipped = Array(items).select { |item| item.credited_quantity.to_i.positive? }
      return if shipped.empty?

      integration = filing_integration(order)
      return if integration.nil?

      exchange = SpreeAvalara.post_sale_record(shipped.first)
      integration.client.create_or_adjust_transaction(
        createTransactionModel: TransactionPresenter.new(
          owner: order, integration: integration, items: shipped, type: 'SalesInvoice',
          code: "#{order.number}-#{exchange&.number}-REPLACEMENT",
          # Dated when the exchange was fulfilled, so a replay on a later day
          # adjusts the document without moving it to another period.
          tax_date: exchange.try(:fulfilled_at),
          commit: integration.commits_documents?,
          tax_identifier: order.resolved_tax_identifier,
          exemptions: order.usable_exemptions
        ).call
      )
    rescue SpreeAvalara::RequestError => error
      raise tax_failure(error, order) unless integration.client.duplicate_document_error?(error)
    end

    # Credits the lines of a return, claim or exchange against the filed
    # document, with the tax their credit rows gave back.
    #
    # @param order [Spree::Order]
    # @param return_items [Array<Spree::ReturnLineItem, Spree::ClaimLineItem, Spree::ExchangeLineItem>]
    # @param amount [BigDecimal, nil] the refund issued; nil = the lines' worth
    # @param tax_date [Time, nil] the original supply date
    # @return [void]
    def refund(order, return_items, amount: nil, tax_date: nil)
      integration = filing_integration(order)
      return if integration.nil?

      presenter = RefundPresenter.new(
        order: order, integration: integration, return_items: return_items,
        amount: amount, tax_date: tax_date, exemptions: order.usable_exemptions,
        # The order's frozen snapshot, as commit uses: the credit has to be
        # filed under the registration the sale was.
        tax_identifier: order.resolved_tax_identifier
      )
      return if presenter.nothing_to_credit?

      integration.client.create_transaction(presenter.call)
    rescue SpreeAvalara::RequestError => error
      raise tax_failure(error, order) unless integration.client.duplicate_document_error?(error)
    end

    private

    def tax_failure(error, owner = nil)
      self.class.tax_failure(error, owner)
    end

    # The integration to file a sale, void or credit with, or nil when nothing
    # is to be filed: nothing is connected, or the merchant leaves recording to
    # another system. A missing integration is reported rather than raised —
    # refusing an order the customer has paid for is worse than a sale the
    # merchant files by hand.
    def filing_integration(order, report_missing: true)
      integration = Integration.active_for(order.store)
      report_disconnected(order) if integration.nil? && report_missing

      integration if integration&.records_documents?
    end

    # A market calculating through Avalara with nothing connected produces no tax
    # at all, which is visible in the storefront and the dashboard — but the
    # reason is not, so it is reported where the host collects errors.
    def report_disconnected(owner)
      Rails.error.report(
        SpreeAvalara::NotConfiguredError.new(
          "Store #{owner.store_id.inspect} calculates tax through Avalara, but no integration is connected"
        ),
        handled: true,
        context: { store_id: owner.store_id, owner: owner.class.name, owner_id: owner.id },
        source: 'spree_avalara'
      )

      nil
    end

    # Decides the company a sale is made under, once, before it is filed: the
    # business entity's as it stands now. Everything filed for the order later,
    # a replayed commit included, reads it back, so a code or a market's entity
    # that changes afterwards moves no document to other books. Recorded before
    # the call, so a filing that fails leaves the same company for its retry
    # and for the credits of the sale.
    def record_company(order, integration)
      return if (order.metadata || {})[SpreeAvalara::COMPANY_CODE_KEY].present?

      stamp(order, SpreeAvalara::COMPANY_CODE_KEY => SpreeAvalara.selling_company_code(order, integration))
    end

    # The document id is informational: void and refund key on the document
    # code, which is the order number. update_column because completion may
    # replay and there is nothing here to validate.
    def stamp(order, values)
      order.metadata = (order.metadata || {}).merge(values)
      order.update_column(:metadata, order.metadata)
    end

    # Provider-scoped: another engine's rows on the same owner — the import VAT
    # a landed-cost provider writes against a duty — are not ours to delete.
    def sweep!(owner)
      owner.tax_lines.where(provider_id: SpreeAvalara::PROVIDER_ID).delete_all

      nil
    end

    # Only the replacement's charge rows: the credit rows on the same lines are
    # what the customer is refunded, and the order's own rows are the sale.
    def sweep_replacement!(items)
      Spree::TaxLine.charges.where(exchange_line_item_id: items.map(&:id), provider_id: SpreeAvalara::PROVIDER_ID).delete_all

      nil
    end

    def fetch(owner, taxable, integration, tax_date, tax_identifier, exemptions, tax_inclusive)
      # Resolved once: the key and the request must name the same company,
      # and an estimate runs on every change to a cart.
      company_code = SpreeAvalara.company_code(owner, integration)
      cache_key = EstimateCacheKey.new(
        owner: owner, items: taxable, integration: integration, company_code: company_code,
        tax_identifier: tax_identifier, exemptions: exemptions, tax_inclusive: tax_inclusive
      )

      # Only successes are cached: the block raises on a refusal, which
      # Rails.cache does not store.
      Rails.cache.fetch(cache_key.key, expires_in: EstimateCacheKey::EXPIRES_IN) do
        integration.client.create_transaction(
          TransactionPresenter.new(
            owner: owner, integration: integration, items: taxable, type: 'SalesOrder',
            tax_date: tax_date, tax_identifier: tax_identifier, exemptions: exemptions,
            tax_inclusive: tax_inclusive, company_code: company_code
          ).call
        )
      end
    end

    def write_lines(owner, taxable, lines)
      lines.each do |line|
        item = line.matching_item(taxable)
        Spree::TaxLine.create!(line.to_tax_line_attributes(item: item, owner: owner))
      end

      taxable.each { |item| store_pre_tax_amount(item, lines) }
    end

    def reset_pre_tax_amount(item)
      return unless item.respond_to?(:pre_tax_amount)

      item.update_column(:pre_tax_amount, basis_for(item))
    end

    def basis_for(item)
      item.respond_to?(:taxable_basis) ? item.taxable_basis : item.amount
    end

    # Mirrors Internal#store_pre_tax_amount: what the item is worth before tax,
    # which the order's pre-tax totals and product revenue read. Only
    # included-in-price tax comes out of the basis; additional tax sits on top.
    def store_pre_tax_amount(item, lines)
      return unless item.respond_to?(:pre_tax_amount)

      basis = basis_for(item)
      line = lines.find { |candidate| candidate.line_number.to_s == item.prefixed_id.to_s }
      basis -= line.amount if line&.included?

      item.update_column(:pre_tax_amount, basis)
    end

    # What the response cannot say for itself: whether a registration was sent,
    # whether an exemption was claimed, and the two ends of the supply.
    #
    # Origins are per line as well as owner-wide, because the request sends a
    # shipFrom per line: an order allocated across warehouses in different
    # countries has no single origin, and classifying every line against one of
    # them reads a domestic line as an intra-community supply, or the reverse.
    # The owner-level value stays as the fallback for a line whose item is not
    # in this set.
    def response_context(owner, taxable, tax_identifier, exemptions)
      {
        identifier_sent: tax_identifier&.value.present?,
        exemption_reasons: Array(exemptions).map(&:reason_code).compact,
        ship_from_country: SpreeAvalara.origin_location(owner)&.country_code,
        ship_from_countries: origin_countries_by_line(owner, taxable),
        ship_to_country: owner.tax_address&.country_code,
        ship_to_countries: taxable.to_h { |item| [item.prefixed_id.to_s, owner.tax_address_for(item)&.country_code] }
      }
    end

    # Keyed by the line number the request used, which is the item's prefixed id.
    def origin_countries_by_line(owner, taxable)
      taxable.each_with_object({}) do |item, countries|
        countries[item.prefixed_id.to_s] = SpreeAvalara.origin_location(owner, item: item)&.country_code
      end
    end
  end
end
