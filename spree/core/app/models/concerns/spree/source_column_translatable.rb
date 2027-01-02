module Spree
  # Translatable text whose own column always holds the store's
  # default-language value, whatever locale a request carries.
  #
  # Custom field labels and values are read straight from their columns by
  # filters, sorting, search documents, exports and the cart-to-order copy,
  # and values are written by shoppers under their storefront's locale. So a
  # plain write sets the default-language text, and a translation is written
  # only through {Spree::TranslatableResource#upsert_translations}.
  #
  # Queries read the columns too, in every language: `where`, `pluck`,
  # `order` and Ransack never reach the translation table.
  module SourceColumnTranslatable
    extend ActiveSupport::Concern
    include Spree::TranslatableResource

    class_methods do
      # The locale-aware scope every translatable model answers to. Here it
      # is the plain relation, since queries read the columns.
      #
      # @return [ActiveRecord::Relation]
      def i18n(**)
        all
      end

      # Whether text is being read in a language other than the one the
      # columns hold, so translations are worth loading with the records.
      #
      # @return [Boolean]
      def reading_translations?
        Mobility.locale.name != Spree::Current.content_locale
      end

      # @param fields [Array<Symbol>] the translated attributes
      # @return [void]
      def translates_beside_source(*fields)
        # Not `Spree.mobility_column_fallback`: the column holds the text
        # with `always_use_translations` on too, so it is never left empty.
        # Without Mobility's query and Ransack plugins a query names the
        # column, whatever the locale.
        translates(*fields, column_fallback: Spree::CONTENT_LOCALE_COLUMN_FALLBACK, query: false, ransack: false)

        fields.each do |field|
          define_method(field) do |**options|
            next self[field] unless translatable?

            translated = super(**options)
            # The column is the last resort where no fallback chain is set up: a job, a console.
            translated.nil? && options[:fallback] != false && !options[:locale] ? self[field] : translated
          end

          define_method(:"#{field}=") do |value, **options|
            next self[field] = value unless translatable?
            next super(value, **options) if @writing_translations || options[:locale]

            Mobility.with_locale(Spree::Current.content_locale) { super(value, **options) }
          end
        end
      end
    end

    # Whether this record's text is translated at all. A record that is not
    # reads and writes its column, and never looks a translation up.
    def translatable?
      true
    end

    # A plain write is the default-language text, so that is what the
    # validations read, whatever language the request is in.
    def read_attribute_for_validation(attribute)
      self.class.translatable_fields.include?(attribute.to_sym) ? self[attribute] : super
    end

    # Runs the block with this record's text read in the default language,
    # the form a plain write takes. An API that writes this text reads it
    # this way too, so reading a record and writing it back changes nothing.
    #
    # @yieldparam record [self]
    # @return [Object] the block's result
    def in_source_language
      Mobility.with_locale(Spree::Current.content_locale) { yield self }
    end

    def upsert_translations(values)
      @writing_translations = true
      super
    ensure
      @writing_translations = false
    end
  end
end
