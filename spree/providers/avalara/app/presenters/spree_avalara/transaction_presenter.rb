module SpreeAvalara
  # A whole cart or order as AvaTax's CreateTransactionModel, shared by the
  # estimate and the filing so the two can never describe the same sale
  # differently.
  class TransactionPresenter
    # @param owner [Spree::Cart, Spree::Order]
    # @param integration [SpreeAvalara::Integration]
    # @param items [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee>]
    # @param type [String] 'SalesOrder' to quote, 'SalesInvoice' to file
    # @param code [String, nil] document code; Avalara generates one for a quote
    # @param commit [Boolean] file the document as committed
    # @param tax_date [Time, nil] the date whose rates apply
    # @param tax_identifier [Spree::TaxIdentifier, nil] the buyer's registration
    # @param exemptions [Array<Spree::TaxExemption>] accepted; placement is Phase 4
    # @param tax_inclusive [Boolean, nil] whether the prices include tax, as core
    #   passes it; nil = ask the owner
    # @param company_code [String, nil] the Avalara company the sale is reported
    #   under; nil = resolved from the owner
    def initialize(owner:, integration:, items:, type:, code: nil, commit: false,
                   tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil, company_code: nil)
      @owner = owner
      @integration = integration
      @company_code = company_code || SpreeAvalara.company_code(owner, integration)
      @items = items
      @type = type
      @code = code
      @commit = commit
      @tax_date = tax_date
      @tax_identifier = tax_identifier
      @exemptions = exemptions
      @tax_inclusive = tax_inclusive.nil? ? owner.tax_inclusive? : tax_inclusive
    end

    # @return [Hash]
    def call
      payload = {
        type: type,
        companyCode: company_code,
        date: document_date,
        commit: commit,
        currencyCode: owner.currency,
        customerCode: SpreeAvalara.customer_code(owner),
        addresses: addresses,
        lines: lines
      }

      payload[:code] = code if code.present?
      payload[:businessIdentificationNo] = tax_identifier.value if tax_identifier&.value.present?
      payload[:purchaseOrderNo] = owner.po_number if owner.po_number.present?
      location_code = SpreeAvalara.reporting_location_code(owner, items)
      payload[:reportingLocationCode] = location_code if location_code

      # `exemptionNo` here, `exemptionCode` on a line — see ItemPresenter for the
      # matrix. Each name is ignored at the other level, silently.
      if (entry = document_exemption)
        entity_use_code = EntityUseCodes.for(entry.reason_code)
        payload[:entityUseCode] = entity_use_code if entity_use_code
        payload[:exemptionNo] = entry.certificate_number if entry.certificate_number.present?
      end

      payload
    end

    # A single claim covering the whole destination with no per-line carve-outs
    # is an order-wide exemption, and saying so once is clearer to Avalara — and
    # to whoever reads the filing — than repeating it on every line. Anything
    # narrower is placed per line instead.
    #
    # @return [Spree::TaxExemption, nil]
    def document_exemption
      return if exemptions.size != 1

      entry = exemptions.first
      return if entry.item_overrides.present?
      return unless entry.covers_jurisdiction?(destination_country, destination_state)
      # On the document it reaches every line, so it must cover each line's own destination: a pickup's is the counter.
      return unless items.all? do |item|
        destination = owner.tax_address_for(item)
        destination && entry.covers_jurisdiction?(destination.country_code, destination.state_code)
      end

      entry
    end

    private

    attr_reader :owner, :integration, :items, :type, :code, :commit,
                :tax_date, :tax_identifier, :exemptions, :tax_inclusive, :company_code

    # Which day's rates apply, read in the store's own zone: a merchant closing
    # a sale late on the 31st means their 31st, not the server's next morning.
    def document_date
      zone = Time.find_zone(owner.store&.preferred_timezone) || Time.zone

      (tax_date || Time.current).in_time_zone(zone).to_date.iso8601
    end

    # The bill-to address rides along for the record; tax follows each line's
    # own shipTo, so the document's only has to read true.
    def addresses
      {
        shipFrom: AddressPresenter.new(SpreeAvalara.origin_location(owner)).call,
        shipTo: AddressPresenter.new(document_destination).call,
        billTo: AddressPresenter.new(owner.bill_address).call
      }.compact
    end

    def lines
      # Placed once on the document, or line by line — never both.
      line_exemptions = document_exemption ? [] : exemptions

      items.map do |item|
        ItemPresenter.new(item: item, owner: owner, tax_included: tax_inclusive,
                          exemptions: line_exemptions).call
      end
    end

    # @return [Spree::Address, nil]
    def document_destination
      return @document_destination if defined?(@document_destination)

      @document_destination = SpreeAvalara.document_destination(owner, items)
    end

    def destination_country
      document_destination&.country_code
    end

    def destination_state
      document_destination&.state_code
    end
  end
end
