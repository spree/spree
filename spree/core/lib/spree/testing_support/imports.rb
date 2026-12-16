module Spree
  module TestingSupport
    module Imports
      # Builds an import's column mappings without moving it out of whatever
      # status the example put it in. Spree::Imports::StartMapping does both,
      # which is right for the pipeline but wrong for a spec that starts an
      # import mid-flight.
      def seed_import_mappings(import)
        status_before = import.status
        Spree.import_start_mapping_workflow.call(import: import)
        import.update_columns(status: status_before, updated_at: Time.current)
        import.reload
      end

      # A historical order written the way an orders import writes one: paid,
      # fulfilled and placed a month ago, with one line of the given variant.
      #
      # @param variant [Spree::Variant] the line's variant
      # @param order [Hash] overrides of the order values
      # @return [Spree::Order]
      def create_imported_order(variant:, store: Spree::Store.default, import: nil, order: {}, quantity: 1, price: 10)
        import ||= FactoryBot.create(:orders_import, store: store, status: :completed)
        values = { number: "IMP#{SecureRandom.hex(4)}", placed_at: 1.month.ago, email: 'imported@example.com',
                   payment_status: 'paid', fulfillment_status: 'fulfilled' }.merge(order)
        result = Spree::Orders::ImportHistorical.call(
          store: store, import: import, order: values,
          lines: [{ sku: variant.sku, name: variant.name, quantity: quantity, price: BigDecimal(price.to_s) }]
        )
        raise "Could not import the order: #{result.error}" if result.failure?

        result.value[:order].reload
      end
    end
  end
end
