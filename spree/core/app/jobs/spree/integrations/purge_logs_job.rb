module Spree
  module Integrations
    # Deletes integration call logs older than
    # `Spree::Config.integration_log_retention_days`.
    #
    # A log row holds the request and response bodies, which carry customer
    # addresses, so it is kept only as long as a merchant needs it to trace a
    # failure.
    #
    # Listed in `Spree::RecurringJobs`, so the upgrade schedules it daily in the host app.
    # Deletes in batches, so one run never holds a long lock on the table, and
    # checkpoints between them, so a worker shutting down interrupts it there.
    # A deleted batch is gone, so a resumed run starts over on what is left.
    class PurgeLogsJob < Spree::BaseJob
      include ActiveJob::Continuable

      def perform
        step :purge
      end

      private

      def purge(step)
        Spree::IntegrationLog.
          where(created_at: ...Spree::Config.integration_log_retention_days.days.ago).
          in_batches do |batch|
            batch.delete_all
            step.checkpoint!
          end
      end
    end
  end
end
