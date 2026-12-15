module Spree
  # Recognises one platform's export for one import type, maps its columns
  # and translates its values. A preset sits on top of the import pipeline:
  # it pre-fills mappings and normalises values, and an import without one
  # behaves as before. See docs/plans/6.2-csv-import-presets-and-order-import.md.
  #
  # Register a subclass in `Spree.import_presets`:
  #
  #   class MyApp::ImportPresets::Acme::Products < Spree::ImportPreset
  #     self.key = 'acme'
  #     self.import_type = 'Spree::Imports::Products'
  #
  #     def self.detect(headers) = headers.include?('Acme SKU') ? 10 : 0
  #     def self.columns = { 'sku' => ['Acme SKU'] }
  #   end
  #
  #   Spree.import_presets << MyApp::ImportPresets::Acme::Products
  class ImportPreset
    class_attribute :key, :import_type, instance_writer: false

    class << self
      # How sure this preset is that the file is its platform's export, from
      # the headers alone so detection never reads more than the preview.
      # Higher wins; 0 means not this platform.
      #
      # @param headers [Array<String>]
      # @return [Integer]
      def detect(_headers)
        0
      end

      # Schema field => headers to try, in order. Current and legacy names
      # both go here, because platforms rename their export columns.
      #
      # @return [Hash{String => Array<String>}]
      def columns
        {}
      end

      # The aliases for one import. Override to leave out a field the store
      # cannot take from this file, or to match columns by pattern.
      #
      # @param import [Spree::Import]
      # @param headers [Array<String>]
      # @return [Hash{String => Array<String>}]
      def columns_for(_import, _headers)
        columns
      end

      # Fields this file must not feed for this import, such as a quantity
      # the file holds for one location when the store keeps stock in
      # several. They stay unmapped even when an earlier import mapped them.
      #
      # @param import [Spree::Import]
      # @return [Array<String>]
      def unavailable_fields(_import)
        []
      end

      # Values the file cannot carry, asked for on the import. Same shape as
      # `Spree::Import.import_options`; an entry here replaces the type's
      # entry of the same name.
      #
      # @return [Array<Hash>]
      def options
        []
      end

      # @return [String] e.g. "Shopify"
      def label
        I18n.t("spree.import_presets.#{key}", default: key.to_s.titleize)
      end

      # The presets registered for an import type.
      #
      # @param import_type [String, Class]
      # @return [Array<Class>]
      def for_type(import_type)
        Spree.import_presets.select { |preset| preset.import_type.to_s == import_type.to_s }
      end

      # @param import_type [String, Class]
      # @param key [String]
      # @return [Class, nil]
      def find_for(import_type, key)
        return if key.blank?

        for_type(import_type).find { |preset| preset.key == key.to_s }
      end

      # The highest-scoring preset for these headers, or nil when none
      # recognises them.
      #
      # @param import_type [String, Class]
      # @param headers [Array<String>]
      # @param candidates [Array<Class>] the presets to choose from
      # @return [Class, nil]
      def detect_for(import_type, headers, candidates: for_type(import_type))
        scored = candidates.map { |preset| [preset, preset.detect(headers).to_i] }
        best, score = scored.max_by(&:last)
        best if score.to_i.positive?
      end
    end

    # @param options [Hash{String => Object}] the import's option values
    def initialize(options: {})
      @options = options.to_h.stringify_keys
    end

    attr_reader :options

    # Translates one row. A pure function: no queries, so it is unit-tested
    # on fixture rows. Runs after the mapping is applied and before the row
    # processor reads the attributes.
    #
    # @param attributes [Hash{String => String}] mapped values by schema field
    # @param raw_row [Hash{String => String}] the file's row by header
    # @return [Hash{String => String}]
    def transform(attributes, _raw_row)
      attributes
    end
  end
end
