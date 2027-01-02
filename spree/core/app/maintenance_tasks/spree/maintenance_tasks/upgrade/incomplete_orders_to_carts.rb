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

        # Incomplete orders that may be 5.x checkouts. 5.x never set cart_id or
        # order_group_id, so an order carrying either was made by a 6.0 checkout.
        #
        # @return [ActiveRecord::Relation<Spree::Order>]
        def self.legacy_orders
          Spree::Order.unscoped.where(completed_at: nil, canceled_at: nil, cart_id: nil, order_group_id: nil)
        end

        # Whether the conversion already finished here: the 6.0 boundary is
        # stamped, or an earlier run succeeded. After that, every incomplete
        # order is a 6.0 draft, such as one staff created in the dashboard.
        #
        # @return [Boolean]
        def self.finished?
          Spree::UpgradeRecord.reached?('6.0') ||
            Spree::MaintenanceTaskRun.where(task_name: name, status: 'succeeded').exists?
        end

        # A run that skipped failed rows still succeeds, so its record says
        # how many orders it left unconverted. A run after the conversion
        # finished converts nothing, and counting would count drafts.
        def after_complete
          return if self.class.finished?

          left = self.class.legacy_orders.count
          tally(:orders_left_unconverted, left) if left.positive?
        end
      end
    end
  end
end
