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
      # The gap left between imported order numbers and Spree's own.
      NUMBER_GAP = 10_000

      # Provider name as the file writes it => a payment method's prefixed id,
      # or `record_only`.
      preference :payment_gateways, :hash, keys: :string, values: :string, default: {}
      # Prefixed ids of the channel and market an order gets when its row names
      # none. Blank means the store's defaults.
      preference :channel_id, :string, default: nil
      preference :market_id, :string, default: nil
      # What the completed import suggests as the start of Spree's own order
      # numbers. Nil when the counter is already past it.
      preference :suggested_order_number_start, :integer, default: nil
      exposes_preferences :payment_gateways, :channel_id, :market_id

      # Checked only while the choices can still change: a method, channel or
      # market deleted later must not block completing or reverting the import.
      validate :payment_gateways_belong_to_store, if: :choosing_order_options?
      validate :channel_and_market_belong_to_store, if: :choosing_order_options?

      def row_processor_class
        Spree::Imports::RowProcessors::OrderLine
      end

      def group_column
        'number'
      end

      def silent_rows?
        true
      end

      # Order numbers keep their case, and `#1001` is the same order as `1001`,
      # as Spree::Orders::ImportHistorical stores it.
      def group_key(value)
        value.to_s.strip.delete_prefix('#').strip.presence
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

      # @return [Array<String>] the payment providers the file names
      def payment_gateway_values
        scanned_values('payment_gateway')
      end

      # @return [Array<String>] providers found in the file with no decision yet
      def unmapped_payment_gateways
        decided = preferred_payment_gateways.to_h.keys
        payment_gateway_values.reject { |gateway| decided.include?(gateway) }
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

      def self.revertable?
        true
      end

      # Imported orders keep their own numbers, so Spree's should start above
      # them with a gap: one more than the highest imported number, rounded up
      # to the next multiple of 10,000. A number already at a multiple still
      # moves up, so the gap is never zero (5400 and 9950 suggest 10001, 10000
      # suggests 20001). Nothing is suggested when numbering is already past it.
      def record_completion
        self.preferred_suggested_order_number_start = suggest_order_number_start
        save!
      end

      # @return [Integer, nil]
      def suggested_order_number_start
        start = preferred_suggested_order_number_start.to_i
        start if start.positive?
      end

      # Deletes an order this import wrote, unless staff changed it in Spree
      # since: that order is kept, and keeps its import.
      def revert_item(order)
        return :not_created unless order.is_a?(Spree::Order) && order.import_id == id
        return :changed if Spree::Orders::ImportHistorical.changed_since_import?(order)

        order.destroy_imported!
        :reverted
      end

      # Placeholder products no remaining order uses go with the orders. Read
      # from the store rather than remembered per order, so a revert that
      # resumed after an interruption cleans up after its first run too.
      def after_revert
        store.products.where(status: 'archived', seller_id: nil).find_each do |product|
          Spree::Products::ImportedPlaceholder.destroy_unused(product)
        end
      end

      def model_class
        Spree::Order
      end

      def self.model_class
        Spree::Order
      end

      private

      def suggest_order_number_start
        highest = store.orders.where.not(import_id: nil).pluck(:number).filter_map do |number|
          number.to_s.scan(/\d+/).max_by { |digits| [digits.length, digits.to_i] }&.to_i
        end.max
        return if highest.nil?

        suggestion = (((highest / NUMBER_GAP) + 1) * NUMBER_GAP) + 1
        counter = Spree::NumberSequence.find_by(store: store, resource_type: 'order')
        current = counter ? counter.value + 1 : store.preferred_order_number_sequence_start.to_i
        suggestion if current < suggestion
      end

      # Cached by the stored file and column: the mapping screen asks again on
      # every read, and a long order history is a large file.
      def scan_file_for(column)
        return [] if column.blank? || !attachment.attached?

        Rails.cache.fetch(['spree/import_scanned_values', store_id, attachment.blob.key, column, preferred_delimiter]) do
          values = Set.new
          attachment.open do |file|
            ::CSV.foreach(file.path, headers: true, col_sep: preferred_delimiter, encoding: 'UTF-8') do |row|
              value = row[column].to_s.strip
              values << value if value.present?
            end
          end
          values.to_a.sort
        end
      end

      def choosing_order_options?
        new_record? || %w[pending mapping].include?(status_in_database)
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
