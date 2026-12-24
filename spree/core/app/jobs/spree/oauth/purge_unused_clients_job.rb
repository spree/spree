module Spree
  module Oauth
    # Deletes OAuth clients known only from their metadata document that nobody
    # approved within a day. Opening the authorization page writes such a row
    # without anyone signing in, so they would otherwise pile up. A client
    # that comes back later is read from its document again.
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
          batch.delete_all
          step.checkpoint!
        end
      end
    end
  end
end
