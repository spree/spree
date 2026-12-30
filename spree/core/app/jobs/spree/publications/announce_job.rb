module Spree
  module Publications
    # Sends `<record>.published` and `<record>.unpublished` for publications
    # that became live or stopped being live with no callback to send them.
    #
    # Scheduled by the host app with no arguments, the same pattern as
    # Spree::StockReservations::ExpireJob: it sweeps the windows that opened
    # or closed since the last run, and how often it runs is how late such an
    # event can be. Queued with a publication class and channels after a bulk
    # publish, whose rows no callback saw.
    #
    # An interrupted run loses nothing: a publication it did not reach is
    # still due on the next. Each is locked and marked before its event is
    # sent, so overlapping runs send it once.
    class AnnounceJob < ::Spree::BaseJob
      queue_as Spree.queues.events

      PUBLICATIONS = %w[Spree::ProductPublication Spree::CategoryPublication Spree::CollectionPublication].freeze

      # @param class_name [String, nil] one of PUBLICATIONS, after a bulk publish
      # @param channel_ids [Array<Integer>, nil] the channels it published on
      def perform(class_name = nil, channel_ids = nil)
        if class_name.nil?
          PUBLICATIONS.each { |name| name.constantize.announce_changes(expired_only: true) }
        elsif PUBLICATIONS.include?(class_name)
          publications = class_name.constantize
          publications.announce_changes(publications.where(channel_id: channel_ids))
        end
      end
    end
  end
end
