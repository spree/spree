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
    # Deletes in batches, so one run never holds a long lock on the table.
    class PurgeLogsJob < Spree::BaseJob
      def perform
        Spree::IntegrationLog.
          where(created_at: ...Spree::Config.integration_log_retention_days.days.ago).
          in_batches.delete_all
      end
    end
  end
end
