module Spree
  module Invoices
    # What a generated invoice, receipt or credit note says, as plain values:
    # the renderer's only input (docs/plans/6.1-invoices-and-receipts.md,
    # Decision 14). Amounts are BigDecimal; a credit note's are negative.
    class Document
      include ActiveModel::Model
      include ActiveModel::Attributes

      # A tax registration as printed: its kind (`eu_vat`, `gb_vat`…) names
      # it, and a number whose kind is not known reads as a tax number.
      class TaxId
        include ActiveModel::Model
        include ActiveModel::Attributes

        attribute :kind, :string
        attribute :value, :string
      end

      # The issuer or the buyer.
      class Party
        include ActiveModel::Model
        include ActiveModel::Attributes

        attribute :name, :string
        attribute :address_lines, default: -> { [] }
        # Spree::Invoices::Document::TaxId values.
        attribute :tax_ids, default: -> { [] }
        attribute :registration_number, :string
      end

      # One sold item, delivery or fee, or the totals of one tax rate.
      # `tax_rate` is a fraction (0.23); `reason` says why no tax is charged.
      class Line
        include ActiveModel::Model
        include ActiveModel::Attributes

        attribute :description, :string
        attribute :quantity, :integer
        attribute :unit_price, :decimal
        attribute :tax_rate, :decimal
        attribute :reason, :string
        attribute :net, :decimal
        attribute :tax, :decimal
        attribute :total, :decimal
      end

      attribute :kind, :string
      # The issuer's own title for an invoice ("VAT invoice", "Tax invoice");
      # the kind's name when blank.
      attribute :title, :string
      attribute :number, :string
      attribute :issued_on, :date
      attribute :supplied_on, :date
      attribute :currency, :string
      # A locale the application has translations for.
      attribute :locale, :string
      attribute :order_number, :string
      # The document a credit note corrects or an invoice replaces.
      attribute :original_number, :string
      attribute :issuer
      attribute :buyer
      attribute :lines, default: -> { [] }
      attribute :tax_summary, default: -> { [] }
      attribute :net_total, :decimal
      attribute :tax_total, :decimal
      attribute :total, :decimal
      # Taxability reasons that need a sentence on the document, and those
      # sentences in the document's language: with the legal basis when the
      # issuer is registered for EU VAT.
      attribute :notes, default: -> { [] }
      attribute :note_texts, default: -> { [] }
      # Free text the issuer prints at the foot: bank details, payment terms,
      # the court that holds its registration.
      attribute :footer, :string
      # The store's logo as PNG or JPEG bytes, or nil.
      attribute :logo

      # @return [Array<String>] every piece of text the document prints
      def texts
        [title, number, order_number, original_number, footer, *lines.map(&:description),
         *[issuer, buyer].flat_map do |party|
           [party.name, party.registration_number, *party.address_lines, *party.tax_ids.map(&:value)]
         end].compact
      end
    end
  end
end
