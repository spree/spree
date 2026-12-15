module Spree
  module Imports
    # Historical orders from another platform, one row per line item. Rows
    # sharing a number are one order, written as a unit by
    # Spree::Orders::ImportHistorical. Orders already imported are matched by
    # their source id, so a newer export can be imported again.
    #
    # Each payment provider the file names maps to one of the store's payment
    # methods, or to record only. Mapping is done once every provider found
    # has been decided.
    class Orders < Spree::Import
      RECORD_ONLY = 'record_only'.freeze

      # Provider name as the file writes it => a payment method's prefixed id,
      # or `record_only`.
      preference :payment_gateways, :hash, default: {}
      # Prefixed ids of the channel and market an order gets when its row names
      # none. Blank means the store's defaults.
      preference :channel_id, :string, default: nil
      preference :market_id, :string, default: nil
      # What the completed import suggests as the start of Spree's own order
      # numbers. Nil when the counter is already past it.
      preference :suggested_order_number_start, :integer, default: nil
      exposes_preferences :payment_gateways, :channel_id, :market_id

      validate :payment_gateways_belong_to_store
      validate :channel_and_market_belong_to_store

      def row_processor_class
        Spree::Imports::RowProcessors::OrderLine
      end

      def group_column
        'number'
      end

      def silent_rows?
        true
      end

      # @return [Spree::Order]
      def process_group!(rows, mappings:, schema_fields:)
        Spree::Imports::GroupProcessors::Order.new(self, rows, mappings: mappings, schema_fields: schema_fields).process!
      end

      # Done once the required columns are mapped and every provider the file
      # names has been decided, even if the decision is record only.
      def mapping_done?
        super && unmapped_payment_gateways.empty?
      end

      # @return [Array<String>] providers found in the file with no decision yet
      def unmapped_payment_gateways
        decided = preferred_payment_gateways.to_h.keys
        scanned_values('payment_gateway').reject { |gateway| decided.include?(gateway) }
      end

      # The distinct values of a mapped field across the whole file.
      #
      # Stand-in for the preset framework's file scan, which collects these
      # when mapping starts; until it lands this streams the file on demand.
      #
      # @param field [String] a schema field name
      # @return [Array<String>]
      def scanned_values(field)
        @scanned_values ||= {}
        @scanned_values[field] ||= scan_file_for(mappings.mapped.find_by(schema_field: field)&.file_column)
      end

      # The store method a provider maps to; nil records the payment only.
      #
      # @param gateway [String, nil]
      # @return [Spree::PaymentMethod, nil]
      def payment_method_for(gateway)
        id = preferred_payment_gateways.to_h[gateway.to_s.strip]
        return if id.blank? || id == RECORD_ONLY

        cached = row_lookup_cache
        cached.fetch([:payment_method, id]) { cached[[:payment_method, id]] = store.payment_methods.listed.find_by_prefix_id(id) }
      end

      def default_channel
        store.channels.find_by_prefix_id(preferred_channel_id) if preferred_channel_id.present?
      end

      def default_market
        store.markets.find_by_prefix_id(preferred_market_id) if preferred_market_id.present?
      end

      # The external reference system the orders are keyed under: the preset's
      # key when the import has one, otherwise `import`.
      def reference_system
        try(:preferred_preset).presence || Spree::Orders::ImportHistorical::DEFAULT_REFERENCE_SYSTEM
      end

      def model_class
        Spree::Order
      end

      def self.model_class
        Spree::Order
      end

      private

      def scan_file_for(column)
        return [] if column.blank? || !attachment.attached?

        values = Set.new
        attachment.open do |file|
          ::CSV.foreach(file.path, headers: true, col_sep: preferred_delimiter, encoding: 'UTF-8') do |row|
            value = row[column].to_s.strip
            values << value if value.present?
          end
        end
        values.to_a.sort
      end

      def payment_gateways_belong_to_store
        preferred_payment_gateways.to_h.each do |gateway, id|
          next if id == RECORD_ONLY
          next if store && store.payment_methods.listed.find_by_prefix_id(id.to_s)

          errors.add(:payment_gateways, :invalid, message: I18n.t('spree.import_orders.unknown_payment_method', gateway: gateway))
        end
      end

      def channel_and_market_belong_to_store
        errors.add(:channel_id, :invalid) if preferred_channel_id.present? && default_channel.nil?
        errors.add(:market_id, :invalid) if preferred_market_id.present? && default_market.nil?
      end
    end
  end
end
