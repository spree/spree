module Spree
  module MaintenanceTasks
    module Upgrade
      # Converts incomplete legacy orders into carts.
      class IncompleteOrdersToCarts < RakeStep
        runs_rake_task 'spree:migrate_incomplete_orders_to_carts'

        attribute :skip_failed_rows, :boolean, default: false
        attribute :batch_size, :integer, default: 250

        passes_to_environment :skip_failed_rows, as: 'SKIP_FAILED_ROWS'
        passes_to_environment :batch_size, as: 'BATCH_SIZE'
      end
    end
  end
end
