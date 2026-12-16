module Spree
  module Imports
    # Deletes what a reverting import created, then moves it to `reverted`.
    #
    # Each record goes in its own transaction with events off. The cursor is
    # the position in the import's list of records, checkpointed after each
    # one, and what was kept is saved as it is found, so a revert interrupted
    # by a deploy resumes where it stopped and reports every record it kept.
    class RevertJob < Spree::Imports::BaseJob
      include ActiveJob::Continuable

      def perform(import_id)
        @import = Spree::Import.find(import_id)
        return unless @import.status == 'reverting'

        Spree::Current.store = @import.store

        step :revert_items, start: 0
        step :finish
      end

      private

      def revert_items(step)
        items = item_keys
        items.drop(step.cursor).each.with_index(step.cursor) do |(item_type, item_id), index|
          item = item_type.safe_constantize&.find_by(id: item_id)
          revert(item) if item
          step.set!(index + 1)
        end
      end

      def revert(item)
        outcome = Spree::Events.disable { ApplicationRecord.transaction { @import.revert_item(item) } }
        return if outcome == :reverted

        entry = { 'item_type' => item.class.api_type, 'item_id' => item.prefixed_id, 'reason' => outcome.to_s }
        @import.update!(preferred_revert_kept: @import.preferred_revert_kept + [entry])
      end

      def finish
        Spree::Events.disable { @import.after_revert }
        @import.update!(status: 'reverted')
      end

      # Every record the import's completed rows wrote, once each and in a
      # fixed order: several rows can point at one record, such as the lines
      # of one order, and the rows outlive the records they point at.
      #
      # @return [Array<Array(String, Integer)>]
      def item_keys
        @import.rows.completed.where.not(item_id: nil).distinct.order(:item_type, :item_id).pluck(:item_type, :item_id)
      end
    end
  end
end
