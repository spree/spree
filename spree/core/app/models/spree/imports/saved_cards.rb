module Spree
  module Imports
    # Links customers to cards already saved at a payment provider, from a
    # file of provider ids: the fallback for providers with no sync, and the
    # mapping file a processor returns after a card transfer
    # (docs/plans/6.2-csv-import-presets-and-order-import.md, section 3).
    #
    # No card data passes through Spree. Every row is confirmed with the
    # provider before it is linked, so a file cannot link a card from another
    # provider account, or another customer's card. A file with a card number
    # anywhere in it, or a column named after a card number or a security
    # code, is refused. A stored row keeps only its mapped columns, and only
    # values that fit their field.
    class SavedCards < Spree::Import
      preference :payment_method_id, :string, default: nil

      # Words in a header that name a card number or a security code,
      # wherever they appear in it ("Credit Card Number", "card_cvv").
      CARD_DATA_HEADER = /
        card[\W_]*(num(ber)?|no\b|\#)|cc[\W_]*(num(ber)?|no\b)|(\A|[\W_])pan([\W_]|\z)|account[\W_]*number|
        cvc|cvv|cv2|(\A|[\W_])cid([\W_]|\z)|security[\W_]*code|verification[\W_]*(value|code)
      /ix
      # Digit groups joined by up to two separators of any kind
      # ("4111.1111.1111.1111", "4111_1111…"), anywhere in a cell. List
      # punctuation is no separator, so "40012345, 40012346" is two numbers.
      # Cells are read in NFKC form first, so full-width digits count too.
      DIGIT_RUN = /\d(?:[^\p{Alnum},;|\r\n]{0,2}\d)*/
      # The prefixes card networks issue numbers under, by length, so an order
      # number, a timestamp or another platform's 13-digit customer id is not
      # read as a card.
      CARD_PREFIXES = { 13 => /\A4/, 14 => /\A3[0689]/, 15 => /\A3[47]/ }.freeze
      LONG_CARD_PREFIX = /\A(?:4|5[1-5]|2[2-7]|35|6)/
      REDACTED = '[removed: looked like a card number]'.freeze
      INVALID = '[removed: not a valid value for this field]'.freeze
      # What a value may look like, by field, so a security code mapped to the
      # expiry month is never stored.
      FIELD_FORMATS = {
        'email' => /\A[^@\s]+@[^@\s]+\z/,
        'customer_profile_id' => /\A[A-Za-z0-9_.:-]{1,255}\z/,
        'payment_profile_id' => /\A[A-Za-z0-9_.:-]{1,255}\z/,
        'brand' => /\A[a-zA-Z][a-zA-Z _-]{0,29}\z/,
        'last_digits' => /\A\d{4}\z/,
        'month' => /\A(0?[1-9]|1[0-2])\z/,
        'year' => /\A(\d{2}|\d{4})\z/,
        'default' => /\A(true|false|yes|no|y|n|1|0)\z/i
      }.freeze

      validate :payment_method_verifies_saved_cards, on: :create
      validate :importer_manages_payment_method, on: :create
      validate :operator_only, on: :create
      validate :no_card_data, on: :create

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

      # Only mapped columns are stored. A card number, or a value that does not
      # fit its field, is replaced, so neither reaches the database even when
      # the file was attached without the check on create.
      #
      # @param csv_row [CSV::Row]
      # @return [Hash]
      def row_data(csv_row)
        fields = row_lookup_cache[:saved_cards_mapped_fields] ||= mappings.mapped.pluck(:file_column, :schema_field).to_h
        csv_row.to_h.slice(*fields.keys).to_h { |column, value| [column, storable_value(fields[column], value)] }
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

      def storable_value(field, value)
        text = value.to_s.strip
        return REDACTED if card_number?(text)

        format = FIELD_FORMATS[field]
        format.nil? || text.empty? || text.match?(format) ? value : INVALID
      end

      def card_number?(text)
        text.unicode_normalize(:nfkc).scan(DIGIT_RUN).any? { |run| card_number_in_run?(run.split(/\D+/)) }
      end

      # Tries every span of whole digit groups, so a card number followed or
      # preceded by other digits ("4111111111111111 123") is still found.
      def card_number_in_run?(groups)
        groups.each_index.any? do |first|
          (first...groups.size).any? do |last|
            digits = groups[first..last].join
            break false if digits.length > 19

            digits.length >= 13 && digits.match?(CARD_PREFIXES.fetch(digits.length, LONG_CARD_PREFIX)) && luhn_valid?(digits)
          end
        end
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

      # Reads the whole stored file, so a card number under any header refuses
      # it, and removes the refused file. Only a stored file can be read, as in
      # `ensure_header_fits_preview`; a file attached from an IO is still
      # filtered row by row.
      def no_card_data
        return unless attachment.attached? && attachment.blob.persisted?
        # Refused by `ensure_attachment_size` already, and never read past the limit.
        return if attachment.blob.byte_size > Spree::Config.max_import_file_size

        error = card_data_error
        return if error.nil?

        errors.add(:attachment, error)
        discard_refused_file
      end

      # A file that cannot be read cannot be shown to hold no card data.
      def card_data_error
        :card_data_columns if card_data_header? || card_number_in_file?
      rescue ::CSV::MalformedCSVError, EncodingError, ArgumentError
        :unreadable_card_file
      end

      def card_data_header?
        csv_headers.any? { |header| header.to_s.strip.match?(CARD_DATA_HEADER) }
      end

      def card_number_in_file?
        attachment.blob.open do |file|
          ::CSV.foreach(file.path, col_sep: preferred_delimiter, encoding: 'bom|utf-8') do |row|
            return true if row.any? { |cell| card_number?(cell.to_s.strip) }
          end
        end
        false
      end

      def discard_refused_file
        blob = attachment.blob
        Rails.cache.delete(['spree/import_csv_preview', store_id, blob.key, CSV_PREVIEW_BYTES])
        blob.purge_later unless ActiveStorage::Attachment.exists?(blob_id: blob.id)
      end
    end
  end
end
