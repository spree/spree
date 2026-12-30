module Spree
  module DataFeeds
    # Queues a regeneration of every active feed. Catches what no event
    # announces, such as a sale price whose start time passes.
    #
    # Continuable: the cursor is the last feed queued.
    class RegenerateAllJob < Spree::BaseJob
      include ActiveJob::Continuable

      queue_as Spree.queues.data_feeds

      def perform
        step :queue
      end

      private

      def queue(step)
        data_feeds = Spree::DataFeed.active.where(store_id: Spree::Store.select(:id)).includes(:store).order(:id)
        data_feeds = data_feeds.where(Spree::DataFeed.arel_table[:id].gt(step.cursor)) if step.cursor

        data_feeds.find_each do |data_feed|
          Spree::Current.with_store(data_feed.store) { data_feed.generate_later }
          step.set!(data_feed.id)
        end
      end
    end
  end
end
