module Spree
  module TranslatableResource
    extend ActiveSupport::Concern

    included do
      extend Mobility
      default_scope { i18n }

      # Before the translations are autosaved, so it has to run first.
      after_update :discard_blank_new_translations, prepend: true
    end

    class_methods do
      def translatable_fields
        const_get(:TRANSLATABLE_FIELDS)
      end

      # The permission a caller needs in order to write this resource's
      # translations.
      #
      # Declared rather than derived from the class name, because several
      # resources are guarded by a permission that is not named after them:
      # option types and values ride `write_products`, a policy rides
      # `write_settings`. Deriving it produced names outside the permission
      # catalog, which a credential could never hold and which the API
      # therefore could not check at all.
      #
      # @return [String, nil] nil for a resource guarded record by record
      def translation_write_permission
        "write_#{Spree::Base.polymorphic_api_type(name).pluralize}"
      end

      # Whether every record of this type in a store can be listed together
      # (the coverage grid). Not when each is read with the permission of
      # another record it belongs to, as a custom field's value is.
      #
      # @return [Boolean]
      def translations_listed_store_wide?
        true
      end

      # Maps a public API field name to the internal Mobility field, for a
      # model whose translatable column is named differently from the field the
      # API exposes. The public name is what the serializer and the translation
      # matrix use. No core model needs this since the option types' and
      # values' +presentation+ column became +label+ in 6.0; it stays as an
      # extension point. Override per model; default is identity.
      #
      # @return [Hash{Symbol=>Symbol}] public_name => internal_field
      def translatable_field_aliases
        {}
      end

      # The translatable fields by their PUBLIC API name (read/write symmetry),
      # substituting any aliased public name for the internal field.
      #
      # @return [Array<Symbol>]
      def public_translatable_fields
        inverse = translatable_field_aliases.invert
        translatable_fields.map { |field| inverse[field] || field }
      end

      # Translatable fields that hold rich text (HTML). Drives generic editor
      # rendering — the translation matrix tags these as +html+ so the SPA shows
      # a rich-text editor instead of a plain input. A +text+ column is
      # type-indistinguishable from a plain string, so the model must declare
      # which of its fields are rich text (via a +RICH_TEXT_TRANSLATABLE_FIELDS+
      # constant). Default is none.
      #
      # @return [Array<Symbol>] public field names
      def translatable_rich_text_fields
        const_defined?(:RICH_TEXT_TRANSLATABLE_FIELDS) ? const_get(:RICH_TEXT_TRANSLATABLE_FIELDS) : []
      end

      # Every record of this type belonging to +store+, for surfaces that read
      # a whole translatable resource type at once (the coverage grid).
      #
      # +for_store+ resolves through the store's own association, or through a
      # model's own +for_store+ scope where there is none to follow (OptionType
      # by its store column, OptionValue through its option type). Its one
      # blind spot is +Spree::Store+: with no `stores` association to follow it
      # falls back to the UNSCOPED class, which would answer with every store in
      # the installation, so that case is narrowed here.
      #
      # @param store [Spree::Store]
      # @return [ActiveRecord::Relation]
      def translatable_scope(store)
        return where(id: store.id) if self <= Spree::Store

        for_store(store).all
      end

      def translation_table_alias
        "#{self::Translation.table_name}_#{Mobility.normalize_locale(Mobility.locale)}"
      end

      def arel_table_alias
        Arel::Table.new(translation_table_alias)
      end

      # Sorts translated fields by the translation, or by the default-language
      # value in the base column when the translation is missing or empty.
      # Ransack sorts them by the translation alone, which leaves untranslated
      # records unordered. On a DISTINCT relation the value is selected as
      # well, because PostgreSQL rejects an ORDER BY the select list lacks.
      #
      # @return [ActiveRecord::Relation]
      def with_translation_fallback_order
        relation = all
        return relation unless relation.order_values.any? { |node| translated_ordering?(node) }

        relation = relation.select(arel_table[Arel.star]) if relation.distinct_value && relation.select_values.empty?
        orders = relation.order_values.map do |node|
          next node unless translated_ordering?(node)

          value = Arel::Nodes::NamedFunction.new('COALESCE', [
            Arel::Nodes::NamedFunction.new('NULLIF', [node.expr, Arel::Nodes.build_quoted('')]),
            arel_table[node.expr.name]
          ])
          relation = relation.select(Arel::Nodes::As.new(value, Arel.sql('translated_sort'))) if relation.distinct_value
          node.class.new(value)
        end

        relation.reorder(orders)
      end

      private

      def translated_ordering?(node)
        node.is_a?(Arel::Nodes::Ordering) &&
          node.expr.is_a?(Mobility::Plugins::Arel::Attribute) &&
          self <= node.expr.backend_class.model_class
      end
    end

    # The permission a caller needs in order to write this record's
    # translations: its class's, unless the record is guarded through another
    # (a custom field's value rides its owner's permission).
    #
    # @return [String]
    delegate :translation_write_permission, to: :class

    # The record a caller must be allowed to update in order to translate
    # this one: itself, unless it is part of another record (a custom field's
    # value belongs to the record it is on).
    #
    # @return [ActiveRecord::Base, nil] nil when that record is gone
    def translation_owner
      self
    end

    def get_field_with_locale(locale, field_name, fallback: false)
      # method will return nil if no translation is present due to fallback: false setting
      public_send(field_name, locale: locale, fallback: fallback)
    end

    # Upserts per-locale, per-field translations.
    #
    # Semantics (omit-to-leave-alone, never implicit-delete):
    # - a locale absent from +values+ is untouched
    # - a field absent within a present locale is untouched
    # - a field set to +""+ writes an empty string (read falls back to source
    #   via Mobility +column_fallback+); +nil+ deletes that cell
    #
    # Value normalization (HTML sanitization, slug parameterization) is owned by
    # the model's own writers — this only routes each value to its setter under
    # the right locale.
    #
    # @param values [Hash{String=>Hash{String=>String,nil}}] locale => { field => value }
    # @raise [ActiveRecord::RecordInvalid] on an unsupported locale or invalid save
    # @return [self]
    def upsert_translations(values)
      return self if values.blank?

      validate_translation_locales!(values.keys)
      # Accept (and write) the PUBLIC field names so read/write are symmetric
      # with the serializer. `label=` etc. delegate to the internal Mobility
      # field under the active locale.
      allowed = self.class.public_translatable_fields.map(&:to_s)

      transaction do
        values.each do |locale, fields|
          Mobility.with_locale(locale) do
            fields.to_h.slice(*allowed).each { |field, value| public_send("#{field}=", value) }
          end
        end
        save!
      end

      self
    end

    # The store whose supported locales gate which translations are allowed and
    # which locales the matrix exposes. The record's own store when it has one,
    # else the current store.
    def translatable_store
      return self if is_a?(Spree::Store)

      current_store = Spree::Current.store
      # The request's store instance already carries its markets, so a batch
      # of records does not re-read them once per record's own store copy.
      return current_store if current_store && try(:store_id) == current_store.id

      try(:store) || current_store
    end

    private

    # Clearing a translation's last value deletes its row, and Mobility then
    # rebuilds a blank one for that locale while it finalizes dirty tracking.
    # Saved, that blank row is either junk or, where translation rows are soft
    # deleted (stores), a duplicate of the deleted row.
    def discard_blank_new_translations
      return unless association(:translations).loaded?

      columns = self.class.translatable_fields.map(&:to_s)
      translations.each do |translation|
        next unless translation.new_record?
        next if columns.any? { |column| translation[column].present? }

        translation.mark_for_destruction
      end
    end

    # @raise [ActiveRecord::RecordInvalid] if any locale isn't supported by the store
    def validate_translation_locales!(locales)
      supported = translatable_store&.supported_locales_list || []
      unsupported = locales.map(&:to_s) - supported.map(&:to_s)
      return if unsupported.empty?

      errors.add(:base, :unsupported_locale, message: "Unsupported locale(s): #{unsupported.join(', ')}")
      raise ActiveRecord::RecordInvalid, self
    end
  end
end
