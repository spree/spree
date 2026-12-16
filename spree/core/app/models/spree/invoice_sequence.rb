module Spree
  # The gapless counter behind a business entity's generated invoice numbers:
  # one per entity, kind and period
  # (docs/plans/6.1-invoices-and-receipts.md, Decision 13).
  #
  # Not `Spree::NumberSequence`: that counter commits on its own, so a number
  # can be lost to a rollback. This one is advanced inside the caller's
  # transaction, and a failed issue hands its number back.
  class InvoiceSequence < Spree.base_class
    belongs_to :business_entity, class_name: 'Spree::BusinessEntity', inverse_of: :invoice_sequences

    validates :kind, inclusion: { in: ->(_) { Spree::Invoice::KINDS } }
    validates :value, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

    class << self
      # The next free number of an entity's series. Call it inside the
      # transaction that saves the invoice.
      #
      # @param business_entity [Spree::BusinessEntity]
      # @param kind [String] invoice | receipt | credit_note
      # @param date [Date] the issue date, which fills `{year}` and `{month}`
      # @return [String]
      def next_number(business_entity:, kind:, date:)
        raise ArgumentError, 'an invoice number must be drawn inside a transaction' unless connection.transaction_open?

        format = business_entity.number_format_for(kind)
        sequence = find_or_create_sequence(business_entity, kind, period_for(format, date))

        sequence.with_lock do
          loop do
            sequence.increment!(:value)
            number = compose(format, date, sequence.value)
            # An uploaded invoice may already hold the number; it fills that
            # place in the series.
            break number unless business_entity.issued_invoices.exists?(kind: kind, number: number)
          end
        end
      end

      private

      def period_for(format, date)
        return date.strftime('%Y-%m') if format.include?('{month}')
        return date.year.to_s if format.include?('{year}')

        ''
      end

      def compose(format, date, value)
        format.gsub('{year}', date.year.to_s).
          gsub('{month}', date.strftime('%m')).
          gsub(Spree::BusinessEntity::NUMBER_TOKEN, value.to_s.rjust(Spree::BusinessEntity::NUMBER_PADDING, '0'))
      end

      def find_or_create_sequence(business_entity, kind, period)
        # In a savepoint, so losing the race to create it leaves the caller's
        # transaction usable.
        transaction(requires_new: true) do
          create_with(value: 0).find_or_create_by!(business_entity: business_entity, kind: kind, period: period)
        end
      rescue ActiveRecord::RecordNotUnique
        # A locking read, so MySQL sees the row the other transaction just
        # committed, past this transaction's snapshot.
        lock.find_by!(business_entity: business_entity, kind: kind, period: period)
      end
    end
  end
end
