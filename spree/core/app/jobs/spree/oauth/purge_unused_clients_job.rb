module Spree
  module Oauth
    # Deletes OAuth clients known only from their metadata document that nobody
    # approved within a day. Opening the consent screen writes such a row, so
    # they would otherwise pile up. A client that comes back later is read from
    # its document again.
    #
    # Listed in `Spree::RecurringJobs`, so the upgrade schedules it daily in the host app.
    class PurgeUnusedClientsJob < Spree::BaseJob
      include ActiveJob::Continuable

      queue_as Spree.queues.oauth

      RETENTION = 1.day

      def perform
        step :purge
      end

      private

      def purge(step)
        Spree::OauthApplication.never_approved.where(created_at: ...RETENTION.ago).in_batches do |batch|
          delete_unused(batch)
          step.checkpoint!
        end
      end

      # An approval locks the client while it writes the grant, so once the
      # lock is ours, checking again sees any approval that got there first.
      def delete_unused(batch)
        Spree::OauthApplication.transaction do
          ids = batch.lock.ids
          Spree::OauthApplication.never_approved.where(id: ids).delete_all
        end
      end
    end
  end
end
