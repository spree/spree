module Spree
  module Invoices
    # Reads an order into a `Spree::Invoices::Document`: who sold, who bought,
    # each line with its net, VAT and gross, and a summary per VAT rate, as
    # Article 226 of the VAT Directive asks an invoice to show.
    class BuildDocument
      # Reasons that need a sentence on the document when no VAT is charged.
      # `gift_card` is the document's own: a card is a prepayment, taxed when
      # it is spent, so its sale carries no tax line to give a reason.
      NOTED_REASONS = %w[reverse_charge intra_community_supply export customer_exempt product_exempt
                         not_subject_to_tax gift_card].freeze
      # The image formats a PDF can embed.
      LOGO_TYPES = %w[image/png image/jpeg].freeze

      # @param order [Spree::Order]
      # @param issuer [Spree::BusinessEntity]
      # @param kind [String] invoice | receipt | credit_note
      # @param number [String]
      # @param issued_on [Date]
      # @param original [Spree::Invoice, nil] the document a credit note corrects or an invoice replaces
      # @param amount [BigDecimal, nil] the gross amount a credit note gives back; the whole order when nil
      # @param invoice_request [Spree::InvoiceRequest, nil] the company the buyer asked to be invoiced as
      # @param logo [String, nil] the store's logo as `logo_for` reads it; read from the store when not given
      def initialize(order:, issuer:, kind:, number:, issued_on:, original: nil, amount: nil, invoice_request: nil,
                     logo: self.class.logo_for(order.store))
        @order = order
        @issuer = issuer
        @kind = kind
        @number = number
        @issued_on = issued_on
        @original = original
        @amount = amount
        @invoice_request = invoice_request
        @logo = logo
      end

      # The store's logo, in a format a PDF can embed.
      #
      # @param store [Spree::Store]
      # @return [String, nil] PNG or JPEG bytes
      def self.logo_for(store)
        attachment = store.logo
        return unless attachment.attached? && LOGO_TYPES.include?(attachment.blob.content_type)

        attachment.download
      rescue ActiveStorage::FileNotFoundError
        nil
      end

      # @return [Spree::Invoices::Document]
      def call
        # The line labels are written in the document's language, like the
        # rest of it.
        I18n.with_locale(locale) do
          lines = kind == 'credit_note' ? credit_lines(original_rows) : sale_lines
          summary = tax_rows(lines)

          notes = summary.map(&:reason).uniq & NOTED_REASONS

          Document.new(
            kind: kind, title: title, number: number, issued_on: issued_on,
            supplied_on: Spree::Invoice.store_date(order.store, order.completed_at),
            currency: order.currency, locale: locale.to_s, order_number: order.number,
            original_number: original&.number, issuer: issuer_party, buyer: buyer_party,
            lines: lines, tax_summary: summary,
            net_total: summary.sum(0.to_d, &:net), tax_total: summary.sum(0.to_d, &:tax), total: summary.sum(0.to_d, &:total),
            notes: notes, note_texts: notes.map { |reason| note_text(reason) },
            footer: issuer.try(:invoice_footer).presence, logo: logo
          )
        end
      end

      private

      attr_reader :order, :issuer, :kind, :number, :issued_on, :original, :amount, :invoice_request, :logo

      # The order's language when the application has it, otherwise the default.
      def locale
        I18n.available_locales.map(&:to_s).include?(order.locale.to_s) ? order.locale : I18n.default_locale
      end

      def sale_lines
        lines = order.line_items.map do |item|
          line(item, [item.name, item.options_text.presence].compact.join(', '), item.quantity, item.discounted_amount,
               reason: ('gift_card' unless item.taxable?))
        end
        lines += order.fulfillments.reject { |fulfillment| fulfillment.cost.to_d.zero? }.map do |fulfillment|
          line(fulfillment, delivery_label(fulfillment), 1, fulfillment.discounted_cost)
        end
        lines += order.fees.map { |fee| line(fee, fee.label, 1, fee.amount) }

        remainder = order.total - lines.sum(0.to_d, &:total)
        lines << untaxed_line(I18n.t('spree.invoices.pdf.other_adjustments'), remainder) unless remainder.zero?
        lines
      end

      # `taxable` is what the row costs after discounts, with any included tax inside.
      def line(record, description, quantity, taxable, reason: nil)
        taxes = taxes_by_record.fetch([record.class.base_class.name, record.id], [])
        included, additional = taxes.partition(&:included).map { |rows| rows.sum(0.to_d, &:amount) }
        net = taxable - included

        Document::Line.new(
          description: description, quantity: quantity, unit_price: quantity.to_i.zero? ? net : net / quantity,
          tax_rate: taxes.sum(0.to_d, &:rate), reason: reason || taxes.filter_map(&:taxability_reason).first,
          net: net, tax: included + additional, total: taxable + additional
        )
      end

      def untaxed_line(description, amount)
        Document::Line.new(description: description, quantity: 1, unit_price: amount, tax_rate: 0.to_d,
                           net: amount, tax: 0.to_d, total: amount)
      end

      def taxes_by_record
        @taxes_by_record ||= order.tax_lines.group_by do |tax_line|
          Spree::TaxLine::ADJUSTABLE_KEYS.each do |class_name, key|
            id = tax_line.public_send(key)
            break [class_name, id] if id
          end
        end
      end

      def tax_rows(lines)
        lines.group_by { |line| [line.tax_rate, line.reason] }.map do |(rate, reason), group|
          Document::Line.new(tax_rate: rate, reason: reason, net: group.sum(0.to_d, &:net),
                             tax: group.sum(0.to_d, &:tax), total: group.sum(0.to_d, &:total))
        end
      end

      # The rates the corrected document charged. An upload, or a document
      # from before Spree kept them, falls back to the order's.
      def original_rows
        original&.tax_rows.presence || tax_rows(sale_lines)
      end

      # A credit note gives back part of the sale, spread across the sale's
      # VAT rates in proportion. The last row takes what rounding leaves, so
      # the document adds up to the refunded amount exactly.
      def credit_lines(sale_rows)
        sale_total = sale_rows.sum(0.to_d, &:total)
        credited = amount || sale_total
        return [] if sale_total.zero?

        left = credited
        sale_rows.each_with_index.map do |row, index|
          gross = index == sale_rows.size - 1 ? left : round(credited * row.total / sale_total)
          left -= gross
          tax = row.total.zero? ? 0.to_d : round(gross * row.tax / row.total)

          Document::Line.new(
            description: I18n.t('spree.invoices.pdf.correction_of', number: original&.number || order.number),
            quantity: 1, unit_price: -(gross - tax), tax_rate: row.tax_rate, reason: row.reason,
            net: -(gross - tax), tax: -tax, total: -gross
          )
        end
      end

      # The issuer's own name for an invoice; receipts and credit notes keep theirs.
      def title
        issuer.try(:invoice_title).presence if kind == 'invoice'
      end

      # An issuer registered for EU VAT cites the article of the VAT
      # Directive behind the exemption, as Article 226 asks.
      def note_text(reason)
        scope = 'spree.invoices.pdf.reasons'
        return I18n.t(reason, scope: scope) unless issuer.tax_identifiers.any? { |identifier| identifier.kind == 'eu_vat' }

        I18n.t(reason, scope: "#{scope}_eu", default: I18n.t(reason, scope: scope))
      end

      def round(amount)
        Spree::Money::Rounding.to_currency(amount, order.currency)
      end

      def delivery_label(fulfillment)
        [I18n.t('spree.invoices.pdf.delivery'), fulfillment.delivery_method&.name].compact.join(': ')
      end

      def issuer_party
        Document::Party.new(
          name: issuer.name, address_lines: address_lines(issuer.address, skip: issuer.name),
          tax_ids: issuer_tax_ids, registration_number: issuer.registration_number
        )
      end

      # A credit note carries the numbers of the document it corrects,
      # whatever the issuer holds by now. A document that printed none (a
      # receipt may), an upload, or one from before Spree kept them gives
      # nothing to repeat, so the issuer's own are read: a credit note from
      # an EU company always needs its number.
      def issuer_tax_ids
        corrected = kind == 'credit_note' ? original&.issuer_tax_identifiers : nil
        rows = corrected.presence || printed_registrations.map { |identifier| { kind: identifier.kind, value: identifier.value } }

        rows.map { |row| Document::TaxId.new(row.to_h.symbolize_keys.slice(:kind, :value)) }
      end

      # Every registration the issuer holds. Of a kind held once per country
      # (a company registered for VAT wherever it keeps stock), only those of
      # the countries the goods ship from.
      def printed_registrations
        issuer.tax_identifiers.sort_by(&:id).group_by(&:kind).flat_map do |_kind, registrations|
          registrations.one? ? registrations : registrations_for_origins(registrations)
        end
      end

      # A country the issuer holds no number for, and an order that ships
      # nothing, fall back to the number of the issuer's own country, then to
      # the first one entered.
      def registrations_for_origins(registrations)
        home = registrations.find { |registration| registration.country_code == issuer.address&.country_code } || registrations.first
        return [home] if ship_from_country_codes.empty?

        ship_from_country_codes.map { |code| registrations.find { |registration| registration.country_code == code } || home }.uniq
      end

      # Where the goods leave from. A download ships from nowhere, whichever
      # stock location holds it.
      def ship_from_country_codes
        @ship_from_country_codes ||= begin
          shipped = order.fulfillments.reject { |fulfillment| fulfillment.canceled? || fulfillment.digital? }
          countries = Spree::StockLocation.with_deleted.where(id: shipped.map(&:stock_location_id).uniq).pluck(:id, :country_code).to_h
          shipped.filter_map { |fulfillment| countries[fulfillment.stock_location_id].presence }.uniq
        end
      end

      # A buyer who asked for an invoice gave the company to invoice. Otherwise
      # a company's order names its legal entity, whose tax number the order
      # carries, and any other order its billing details.
      def buyer_party
        address = invoice_request&.billing_address || order.bill_address || order.ship_address
        name = invoice_request&.company_name.presence || order.company_legal_entity&.name.presence ||
               address&.company.presence || address&.full_name.presence || order.email
        # A requested number was typed with no kind; the order's own says its kind.
        tax_id = if invoice_request&.tax_id.present?
                   Document::TaxId.new(value: invoice_request.tax_id)
                 elsif order.tax_identifier
                   Document::TaxId.new(kind: order.tax_identifier.kind, value: order.tax_identifier.value)
                 end

        Document::Party.new(name: name, address_lines: address_lines(address, skip: name), tax_ids: [tax_id].compact)
      end

      def address_lines(address, skip: nil)
        return [] if address.nil?

        # "San Francisco, CA 94104" where addresses carry a state, "00-503 Warszawa" elsewhere.
        locality = if address.state_text.present?
                     "#{address.city}, #{address.state_text} #{address.postal_code}".strip
                   else
                     [address.postal_code, address.city].compact_blank.join(' ')
                   end

        [address.company, address.full_name, address.address1, address.address2, locality, address.country&.name].
          compact_blank.uniq - [skip]
      end
    end
  end
end
