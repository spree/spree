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
        # stamped, or an earlier run succeeded. After that, no incomplete order
        # is converted: it is a 6.0 draft, such as one staff created in the
        # dashboard, or one a run with SKIP_FAILED_ROWS=true left behind.
        #
        # @return [Boolean]
        def self.finished?
          Spree::UpgradeRecord.reached?('6.0') ||
            Spree::MaintenanceTaskRun.exists?(task_name: name, status: 'succeeded')
        end

        RUNNER_OWNED = :spree_incomplete_orders_to_carts_runner_owned

        # Records a rake run made outside the runner (`spree task`, bare rake)
        # as a succeeded run, so `finished?` sees it. The runner records its
        # own run, so the rake body it invokes records nothing. Another run
        # that is queued or stalled doesn't stop a direct run recording itself.
        #
        # @param started_at [Time]
        def self.record_direct_run!(started_at:)
          return if Thread.current[RUNNER_OWNED]

          Spree::MaintenanceTaskRun.create!(
            task_name: name,
            status: 'succeeded',
            initiated_via: 'cli',
            started_at: started_at,
            ended_at: Time.current
          )
        end

        def process
          previous = Thread.current[RUNNER_OWNED]
          Thread.current[RUNNER_OWNED] = true
          super
        ensure
          Thread.current[RUNNER_OWNED] = previous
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
