module Spree
  module Imports
    module RowProcessors
      # One gift card. A card is matched on `source_id` when the file has one,
      # stored as an external reference, and otherwise on its code. A new card
      # takes the file's code, or a generated one; a re-import updates the
      # balance and expiry of the card it matched and never changes its code.
      class GiftCard < Base
        # A plain decimal, or money as the gift card export formats it
        # ("$1,250.00", "1.250,00 €"). A sign on either side, or an accounting
        # "(5.00)", is refused rather than read as a positive amount.
        FORMATTED_AMOUNT = /\A[^\d()+-]*(\d[\d.,'’[:space:]]*)[^\d()+-]*\z/

        # The external reference system a card's `source_id` is kept under.
        REFERENCE_SYSTEM = 'import'.freeze

        def initialize(row, **)
          super
          @store = import.store
        end

        attr_reader :store

        # @return [Spree::GiftCard]
        def process!
          raise ArgumentError, I18n.t('spree.gift_card_import_not_permitted') unless import.current_ability.can?(:create, Spree::GiftCard)

          gift_card = find_gift_card || store.gift_cards.new(import: import, created_by: import.user)

          Spree::GiftCard.transaction do
            # Locked as Spree::GiftCards::Apply locks it, so a shopper cannot
            # start spending the card between this check and the save.
            gift_card.lock! if gift_card.persisted?
            if gift_card.persisted? && gift_card.used_in_store?
              raise ArgumentError, I18n.t('spree.gift_card_import_used_in_store', code: gift_card.masked_code)
            end
            # Another import may have given the card a different source id
            # between the lookup and the lock.
            if gift_card.persisted? && source_id.present? && gift_card.external_id_for(REFERENCE_SYSTEM).present? &&
               gift_card.external_id_for(REFERENCE_SYSTEM) != source_id
              raise ArgumentError, I18n.t('spree.gift_card_import_code_taken', code: gift_card.masked_code)
            end

            assign_attributes(gift_card)
            gift_card.save!
            # Linked in the same commit as the card, so a row cut off before
            # it is marked completed still shows the card it issued.
            row.item = gift_card
            row.update_columns(item_type: gift_card.class.name, item_id: gift_card.id) if row.persisted?
            gift_card.set_external_id(REFERENCE_SYSTEM, source_id) if source_id.present?
          end

          gift_card
        end

        private

        # A card an earlier import matched by code, before the file carried
        # source ids, is found by its code once and gains the reference then.
        # A card with another source id under this system is a different card.
        def find_gift_card
          if source_id.present?
            store.gift_cards.with_external_id(REFERENCE_SYSTEM, source_id).first || find_unreferenced_by_code
          elsif code.present?
            store.gift_cards.find_by(code: code.downcase)
          else
            issued_by_this_row
          end
        end

        # A row retried after it failed past issuing its card finds that card
        # again, rather than issuing a second one under a new code.
        def issued_by_this_row
          store.gift_cards.find_by(id: row.item_id, import_id: import.id) if row.item_type == 'Spree::GiftCard'
        end

        def find_unreferenced_by_code
          return if code.blank?

          gift_card = store.gift_cards.find_by(code: code.downcase)
          gift_card if gift_card && gift_card.external_id_for(REFERENCE_SYSTEM).blank?
        end

        def assign_attributes(gift_card)
          currency = currency_for(attributes['currency'])
          amount = amount_for(attributes['amount'], 'amount', currency)
          raise ArgumentError, I18n.t('spree.gift_card_import_invalid_amount', value: attributes['amount'].to_s.strip) unless amount&.positive?

          amount_used = amount_used_for(gift_card, amount, currency)
          gift_card.code = code if gift_card.new_record? && code.present?
          gift_card.currency = currency
          gift_card.amount = amount
          gift_card.amount_used = amount_used
          # A file with no expiry column leaves a matched card's expiry alone.
          gift_card.expires_at = date_for(attributes['expires_at']) if gift_card.new_record? || mapped?('expires_at')
          gift_card.customer = find_customer || gift_card.customer if attributes['customer_email'].present?
          assign_status(gift_card)
        end

        # A file may state what was spent or what is left; the other follows.
        # A file with neither column leaves a matched card's spending alone.
        def amount_used_for(gift_card, amount, currency)
          used = amount_for(attributes['amount_used'], 'amount_used', currency)
          remaining = amount_for(attributes['amount_remaining'], 'amount_remaining', currency)
          used ||= if remaining
                     amount - remaining
                   elsif gift_card.persisted? && !mapped?('amount_used') && !mapped?('amount_remaining')
                     gift_card.amount_used
                   else
                     BigDecimal('0')
                   end
          return used if used.between?(0, amount)

          raise ArgumentError, I18n.t('spree.gift_card_import_invalid_balance', amount: amount, used: used)
        end

        # A canceled card stays canceled, and a file can cancel one: Spree's
        # own export writes the status, and a canceled card with money left
        # must not come back spendable. Otherwise the status follows the
        # balance, as redeeming it in the store would have left it.
        def assign_status(gift_card)
          gift_card.status = 'canceled' if attributes['status'].to_s.strip.downcase == 'canceled'
          return if gift_card.canceled?

          if gift_card.amount_used >= gift_card.amount
            gift_card.status = 'redeemed'
            gift_card.redeemed_at ||= Time.current
          else
            gift_card.status = gift_card.amount_used.positive? ? 'partially_redeemed' : 'active'
            gift_card.redeemed_at = nil
          end
        end

        # Customers come in from their own import first. An email that names
        # no customer leaves a new card unlinked, and a matched card with the
        # customer it has, rather than failing the row.
        def find_customer
          return unless import.permitted?('read_customers')

          email = attributes['customer_email'].to_s.strip.downcase
          # Through the importer's permissions, as the gift card API resolves
          # a customer: someone who may not read customers links none.
          cached_lookup(:gift_card_import_customer, email) do
            Spree.customer_class.accessible_by(import.current_ability, :show).find_by(email: email)
          end
        end

        def source_id
          attributes['source_id'].to_s.strip.presence
        end

        def mapped?(field)
          cached_lookup(:gift_card_import_mapped_fields) { import.mappings.mapped.pluck(:schema_field) }.include?(field)
        end

        def code
          attributes['code'].to_s.squish.presence
        end

        def currency_for(value)
          currency = value.to_s.strip.upcase
          raise ArgumentError, I18n.t('spree.gift_card_import_currency_required') if currency.blank?
          return currency if cached_lookup(:gift_card_import_currencies) { store.supported_currencies_list.map(&:iso_code) }.include?(currency)

          raise ArgumentError, I18n.t('spree.gift_card_import_unsupported_currency', currency: currency)
        end

        def amount_for(value, column, currency)
          text = value.to_s.strip
          return nil if text.blank?

          match = text.match(FORMATTED_AMOUNT)
          raise ArgumentError, I18n.t('spree.import_invalid_number', column: column, value: text) if match.nil?

          Spree::Money::Rounding.parse_decimal(plain_decimal(match[1].gsub(/['’[:space:]]/, ''), currency))
        rescue Spree::Money::InvalidFormat
          raise ArgumentError, I18n.t('spree.import_invalid_number', column: column, value: text)
        end

        # The export writes the separators of the locale it ran in, not the
        # currency's, so the decimal mark is read from the text. With both "."
        # and "," the last one is the mark ("€1,250.00", "1.250,00 €"). A lone
        # mark followed by no more than the currency's decimals is the mark
        # ("75.5", "10,50"); otherwise it separates thousands ("1,250", or
        # "1.000" yen), and anything else is refused rather than rescaled.
        def plain_decimal(digits, currency)
          marks = digits.scan(/[.,]/)
          return digits if marks.empty?

          decimal_mark = marks.last
          if marks.uniq.many?
            raise Spree::Money::InvalidFormat if marks.count(decimal_mark) > 1

            return with_decimal_mark(digits, decimal_mark)
          end

          groups = digits.split(decimal_mark, -1)
          return with_decimal_mark(digits, decimal_mark) if marks.one? && groups.last.length <= Spree::Money::Rounding.precision(currency)
          raise Spree::Money::InvalidFormat unless groups.drop(1).all? { |group| group.length == 3 }

          digits.delete('.,')
        end

        def with_decimal_mark(digits, decimal_mark)
          position = digits.rindex(decimal_mark)
          "#{digits[0...position].delete('.,')}.#{digits[(position + 1)..]}"
        end

        def date_for(value)
          text = value.to_s.strip
          return nil if text.blank?

          Date.iso8601(text.first(10))
        rescue Date::Error
          raise ArgumentError, I18n.t('spree.gift_card_import_invalid_date', value: text)
        end
      end
    end
  end
end
