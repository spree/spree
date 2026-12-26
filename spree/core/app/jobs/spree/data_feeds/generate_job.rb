module Spree
  module DataFeeds
    # Writes every file of one feed, then deletes the files of markets and
    # languages it no longer covers, so no stale prices stay served. One run
    # per feed at a time: the schedule, a change and a merchant's request may
    # all queue one.
    #
    # Continuable by step. A resumed run writes every file again, since the
    # markets and languages may have changed meanwhile.
    class GenerateJob < Spree::BaseJob
      include ActiveJob::Continuable

      queue_as Spree.queues.data_feeds

      if respond_to?(:limits_concurrency)
        limits_concurrency to: 1, key: ->(data_feed_id, *) { data_feed_id }, group: 'spree_data_feeds', duration: 1.hour
      end

      # @param data_feed_id [Integer]
      # @param stale_at [Time, nil] the marker a delayed run was queued for, nil
      #   for a run that always generates
      def perform(data_feed_id, stale_at = nil)
        @stale_at = stale_at
        @data_feed = Spree::DataFeed.find_by(id: data_feed_id)
        return unless @data_feed&.active?

        previous_fallbacks = Mobility.store_based_fallbacks
        Spree::Current.store = @data_feed.store
        Spree::Locales::SetFallbackLocaleForStore.new.call(store: @data_feed.store)

        step :clear_stale
        return if @superseded

        step :generate
      ensure
        # Nothing clears them between two jobs of one worker thread, and a later
        # job would write a category's translated permalink from them.
        Mobility.store_based_fallbacks = previous_fallbacks if previous_fallbacks
      end

      private

      # Cleared first, so a change made while the feed generates queues the
      # next run. A delayed run whose marker is gone has nothing to do: another
      # run took it, and a later change queued a run of its own.
      def clear_stale
        data_feeds = Spree::DataFeed.where(id: @data_feed.id)
        data_feeds = data_feeds.where(stale_at: @stale_at) if @stale_at
        @superseded = data_feeds.update_all(stale_at: nil).zero? && @stale_at.present?
      end

      # Writes the files, then deletes the rest, from one reading of the
      # markets and languages, so a file is never kept without being written.
      def generate
        targets = @data_feed.file_targets
        # Listed before any is written, so whoever watches the run sees every
        # file it has left to write.
        list_files(targets)
        targets.each do |target|
          # Listed again, since turning the feed off and on deletes the files.
          file = list_files([target]).first
          # None once the feed is turned off, deleted or moved to another market.
          file&.generate
        end
        delete_files_except(targets)
      end

      # Under the feed's lock, so a file another run lists for a market chosen
      # meanwhile is never taken for one left over.
      def delete_files_except(targets)
        @data_feed.with_lock do
          next unless @data_feed.active?

          # Read again too: a language restored during the run keeps its file.
          kept = (targets + @data_feed.file_targets).map { |market, locale| [market.id, locale] }
          @data_feed.files.each do |file|
            file.destroy! unless kept.include?([file.market_id, file.locale])
          end
        end
      rescue ActiveRecord::RecordNotFound
        nil # Deleted since the run started, and its files with it.
      end

      # Under the feed's lock, as the cleanup after a change is, so no file is
      # listed again once the feed is turned off or moved to another market.
      #
      # @return [Array<Spree::DataFeedFile>] none for a feed that is off or gone
      def list_files(targets)
        @data_feed.with_lock do
          next [] unless @data_feed.active?

          (targets & @data_feed.file_targets).map { |market, locale| @data_feed.files.find_or_create_by!(market: market, locale: locale) }
        end
      rescue ActiveRecord::RecordNotFound
        [] # Deleted since the run started.
      end
    end
  end
end
