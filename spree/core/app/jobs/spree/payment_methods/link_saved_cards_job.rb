module Spree
  module PaymentMethods
    # Runs one Spree::SavedCardSync: walks the provider's customers and links
    # their saved cards.
    #
    # A Continuation, with the last provider customer linked as its cursor,
    # so a deploy mid-run resumes with the next customer. The cursor and the
    # counts are written to the sync record after every customer, because the
    # record is what the dashboard polls and what a resumed execution starts
    # from. Linking is idempotent, so a customer linked twice is harmless.
    class LinkSavedCardsJob < ::Spree::BaseJob
      include ActiveJob::Continuable

      # @param sync_id [Integer]
      def perform(sync_id)
        @sync = Spree::SavedCardSync.find_by(id: sync_id)
        return if @sync.nil? || !@sync.active?

        step :link_cards
        step :finish
      end

      private

      attr_reader :sync

      def link_cards(step)
        sync.update_columns(status: 'running', started_at: sync.started_at || Time.current, updated_at: Time.current)
        service = Spree::PaymentMethods::LinkSavedCards.new(payment_method: sync.payment_method)
        @baseline = counts_of(sync)

        Spree::Current.with_store(sync.store) do
          service.call(since: sync.since, after: sync.cursor) do |provider_customer|
            persist_progress(service, provider_customer.profile_id)
            step.set!(provider_customer.profile_id)
          end
        end
      rescue StandardError => e
        fail_sync(e)
      end

      def finish
        # A run marked stalled while it was still going stays failed.
        return if @failed || !sync.reload.active?

        sync.update_columns(status: 'completed', completed_at: Time.current, updated_at: Time.current)
      end

      def persist_progress(service, cursor)
        sync.update_columns(
          cursor: cursor,
          matched_customers_count: @baseline[:matched_customers_count] + service.matched_customers_count,
          linked_cards_count: @baseline[:linked_cards_count] + service.linked_cards_count,
          skipped_cards_count: @baseline[:skipped_cards_count] + service.skipped_cards_count,
          unmatched_customers_count: @baseline[:unmatched_customers_count] + service.unmatched_customers_count,
          unmatched_customers: (@baseline[:unmatched_customers] + service.unmatched_customers).
                               uniq.first(Spree::SavedCardSync::UNMATCHED_CUSTOMERS_LIMIT),
          updated_at: Time.current
        )
      end

      def counts_of(record)
        {
          matched_customers_count: record.matched_customers_count,
          linked_cards_count: record.linked_cards_count,
          skipped_cards_count: record.skipped_cards_count,
          unmatched_customers_count: record.unmatched_customers_count,
          unmatched_customers: Array(record.unmatched_customers)
        }
      end

      # The provider's own words reach the merchant, so they know what to fix.
      def fail_sync(error)
        @failed = true
        Rails.error.report(error, handled: true, context: { saved_card_sync_id: sync.id }, source: 'spree.payments')
        sync.update_columns(status: 'failed', error_message: error.message.to_s.truncate(1000),
                            completed_at: Time.current, updated_at: Time.current)
      end
    end
  end
end
