module Spree
  module Imports
    # Deletes what a reverting import created, one record at a time and with
    # events off, then moves the import to `reverted`. Each record goes in its
    # own transaction, so a retry after a crash picks up the records left.
    class RevertJob < Spree::Imports::BaseJob
      ITEMS_BATCH_SIZE = 100

      def perform(import_id)
        import = Spree::Import.find(import_id)
        return unless import.status == 'reverting'

        Spree::Current.store = import.store
        kept = []

        Spree::Events.disable do
          each_item(import) do |item|
            outcome = ApplicationRecord.transaction { import.revert_item(item) }
            next if outcome == :reverted

            kept << { 'item_type' => item.class.api_type, 'item_id' => item.prefixed_id, 'reason' => outcome.to_s }
          end
          import.after_revert
        end

        import.update!(status: 'reverted', preferred_revert_kept: kept)
      end

      private

      # Every record the import's completed rows wrote, once each: several rows
      # can point at one record, such as the lines of one order.
      def each_item(import, &block)
        import.rows.completed.where.not(item_id: nil).distinct.pluck(:item_type, :item_id).
          group_by(&:first).each do |item_type, pairs|
            klass = item_type.safe_constantize
            next if klass.nil?

            pairs.map(&:last).each_slice(ITEMS_BATCH_SIZE) do |ids|
              klass.where(id: ids).find_each(&block)
            end
          end
      end
    end
  end
end
