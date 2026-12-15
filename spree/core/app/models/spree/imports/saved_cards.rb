module Spree
  module Imports
    # Links customers to cards already saved at a payment provider, from a
    # file of provider ids: the fallback for providers with no sync, and the
    # mapping file a processor returns after a card transfer
    # (docs/plans/6.2-csv-import-presets-and-order-import.md, section 3).
    #
    # No card data passes through Spree. Every row is confirmed with the
    # provider before it is linked, so a file cannot link a card from another
    # provider account, or another customer's card. Columns that look like a
    # card number or a security code refuse the file, and a value that looks
    # like a card number is removed before a row is stored.
    class SavedCards < Spree::Import
      preference :payment_method_id, :string, default: nil

      # Headers that name a card number or a security code.
      CARD_DATA_HEADER = /
        \A\W*
        (card[\W_]*num(ber)?|cc[\W_]*num(ber)?|pan|account[\W_]*number|
         cvc2?|cvv2?|cv2|cid|security[\W_]*code|verification[\W_]*(value|code))
        \W*\z
      /ix
      # A whole cell of 13 to 19 digits, optionally grouped by spaces or dashes.
      # Only the whole cell: digits inside an email or an id are not a card.
      CARD_NUMBER_CANDIDATE = /\A\d(?:[ -]?\d){12,18}\z/
      REDACTED = '[removed: looked like a card number]'.freeze

      validate :payment_method_verifies_saved_cards, on: :create
      validate :importer_manages_payment_method, on: :create
      validate :operator_only, on: :create
      validate :no_card_data_columns, on: :create

      def row_processor_class
        Spree::Imports::RowProcessors::SavedCard
      end

      def model_class
        Spree::CreditCard
      end

      def self.model_class
        Spree::CreditCard
      end

      # Cards are customer data. Linking them also needs the permission that
      # manages payment methods: see `additional_required_scopes`.
      def self.required_scope
        :customers
      end

      def self.additional_required_scopes
        [:settings]
      end

      def self.revertable?
        true
      end

      # The method whose provider account holds the cards. Read through the
      # store, so an id from another store answers nil and the import is refused.
      #
      # @return [Spree::PaymentMethod, nil]
      def payment_method
        return if preferred_payment_method_id.blank? || store.nil?

        store.payment_methods.find_by(id: preferred_payment_method_id)
      end

      # @param payment_method [Spree::PaymentMethod, nil]
      def payment_method=(payment_method)
        self.preferred_payment_method_id = payment_method&.id&.to_s
      end

      # @return [String, nil]
      def payment_method_prefixed_id
        Spree::PaymentMethod.prefixed_id_for(preferred_payment_method_id) if preferred_payment_method_id.present?
      end

      # Only mapped columns are stored, and a cell that holds a card number is
      # replaced, so no card number reaches the database even when the file
      # holds one.
      #
      # @param csv_row [CSV::Row]
      # @return [Hash]
      def row_data(csv_row)
        mapped_columns = row_lookup_cache[:saved_cards_mapped_columns] ||= mappings.mapped.pluck(:file_column)
        csv_row.to_h.slice(*mapped_columns).transform_values { |value| redact_card_number(value) }
      end

      # Removes a card this import linked. A card a Spree payment used stays,
      # and so does a card that was already linked before this import.
      #
      # @param card [Spree::CreditCard]
      # @return [Symbol] :reverted, or why the card was kept
      def revert_item(card)
        return :already_linked unless card.is_a?(Spree::CreditCard) && card.import_id == id
        return :used_by_payment if card.payments.exists?

        # Removed for good: a soft-deleted card reads as one the customer
        # removed, which a later import would refuse to link again.
        card.really_destroy!
        :reverted
      end

      private

      def redact_card_number(value)
        return value unless value.is_a?(String) && value.strip.match?(CARD_NUMBER_CANDIDATE)

        luhn_valid?(value.strip.delete(' -')) ? REDACTED : value
      end

      def luhn_valid?(digits)
        sum = digits.reverse.each_char.with_index.sum do |char, index|
          digit = char.to_i
          next digit if index.even?

          doubled = digit * 2
          doubled > 9 ? doubled - 9 : doubled
        end
        (sum % 10).zero?
      end

      def payment_method_verifies_saved_cards
        method = payment_method
        if method.nil?
          errors.add(:payment_method, :blank)
        elsif !method.supports_saved_card_verification?
          errors.add(:payment_method, :saved_card_verification_unsupported)
        end
      end

      # Defense in depth behind the API's permission check, for imports
      # started any other way.
      def importer_manages_payment_method
        method = payment_method
        return if method.nil? || user.nil?
        return if current_ability.can?(:update, method) && current_ability.can?(:create, Spree::CreditCard)

        errors.add(:payment_method, :saved_card_linking_not_permitted)
      end

      def operator_only
        errors.add(:seller, :invalid) if seller.present?
      end

      # Only a stored file can be read, as in `ensure_header_fits_preview`.
      # A file attached from an IO is still filtered row by row.
      def no_card_data_columns
        return unless attachment.attached? && attachment.blob.persisted?
        return unless csv_headers.any? { |header| header.to_s.strip.match?(CARD_DATA_HEADER) }

        errors.add(:attachment, :card_data_columns)
      end
    end
  end
end
