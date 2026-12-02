module Spree
  module Invoices
    # What a generated invoice, receipt or credit note says, as plain values:
    # the renderer's only input (docs/plans/6.1-invoices-and-receipts.md,
    # Decision 14). Amounts are BigDecimal; a credit note's are negative.
    class Document
      include ActiveModel::Model
      include ActiveModel::Attributes

      # The issuer or the buyer.
      class Party
        include ActiveModel::Model
        include ActiveModel::Attributes

        attribute :name, :string
        attribute :address_lines, default: -> { [] }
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
      # Taxability reasons that need a sentence on the document.
      attribute :notes, default: -> { [] }

      # @return [Array<String>] every piece of text the document prints
      def texts
        [number, order_number, original_number, *lines.map(&:description),
         *[issuer, buyer].flat_map { |party| [party.name, party.registration_number, *party.address_lines, *party.tax_ids] }].compact
      end
    end
  end
end
