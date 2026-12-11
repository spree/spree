class CreateSpreeSubscriptions < ActiveRecord::Migration[8.1]
  # Plans, subscriptions, their items and billing cycles
  # (docs/plans/6.2-subscriptions.md, Models).
  def change
    create_table :spree_subscription_plans do |t|
      t.references :store, null: false
      t.string :name, null: false
      t.string :interval_unit, null: false
      t.integer :interval_count, null: false, default: 1
      t.integer :lead_days
      t.boolean :active, null: false, default: true
      t.integer :position, null: false, default: 0
      if t.respond_to?(:jsonb)
        t.jsonb :metadata
      else
        t.json :metadata
      end
      t.datetime :deleted_at
      t.timestamps
    end
    add_index :spree_subscription_plans, :deleted_at

    create_table :spree_subscription_plan_products do |t|
      t.references :subscription_plan, null: false, index: false
      t.references :product, null: false
      t.boolean :one_time_purchase_allowed, null: false, default: true
      t.timestamps
    end
    add_index :spree_subscription_plan_products, [:subscription_plan_id, :product_id], unique: true,
                                                                                       name: 'idx_subscription_plan_products_unique'

    create_table :spree_subscriptions do |t|
      t.string :number, null: false
      t.string :status, null: false
      t.references :store, null: false, index: false
      t.references :customer, null: false
      t.string :currency, null: false
      t.references :channel, index: false
      t.references :market, index: false

      # Cadence is copied from the plan, so editing a plan never changes
      # existing subscriptions.
      t.references :subscription_plan, null: false
      t.string :interval_unit, null: false
      t.integer :interval_count, null: false, default: 1
      t.integer :lead_days

      t.datetime :anchored_at
      t.datetime :next_renewal_at
      t.datetime :current_period_start
      t.datetime :current_period_end

      t.references :payment_method
      t.references :payment_source, polymorphic: true
      t.references :ship_address, index: false
      t.references :bill_address, index: false
      t.references :delivery_method, index: false

      t.datetime :paused_at
      t.datetime :resume_at
      t.datetime :cancel_at
      t.datetime :canceled_at
      t.string :cancellation_reason

      t.references :origin_order
      if t.respond_to?(:jsonb)
        t.jsonb :metadata
      else
        t.json :metadata
      end
      t.timestamps
    end
    add_index :spree_subscriptions, :number, unique: true
    add_index :spree_subscriptions, [:store_id, :status]

    create_table :spree_subscription_items do |t|
      t.references :subscription, null: false
      t.references :variant, null: false
      t.integer :quantity, null: false, default: 1
      t.decimal :price, precision: 19, scale: 4, null: false, default: 0
      t.string :currency, null: false
      t.references :origin_line_item
      t.timestamps
    end

    create_table :spree_subscription_cycles do |t|
      t.references :subscription, null: false, index: false
      t.integer :sequence, null: false
      t.datetime :period_start, null: false
      t.datetime :period_end, null: false
      t.datetime :scheduled_at, null: false
      t.datetime :prepare_at
      t.string :status, null: false
      t.references :order
      t.integer :attempts_count, null: false, default: 0
      t.datetime :next_attempt_at
      t.text :last_error
      t.datetime :action_required_at
      t.datetime :notified_at
      t.datetime :processed_at
      t.timestamps
    end
    # The idempotency anchor for renewals: a job that runs twice cannot
    # create a second cycle for the same period.
    add_index :spree_subscription_cycles, [:subscription_id, :sequence], unique: true,
                                                                         name: 'idx_subscription_cycles_on_subscription_sequence'
    add_index :spree_subscription_cycles, [:status, :scheduled_at]
    add_index :spree_subscription_cycles, [:status, :prepare_at]
    add_index :spree_subscription_cycles, [:status, :next_attempt_at]

    add_reference :spree_line_items, :subscription_plan, index: false
    add_reference :spree_line_items, :subscription_item
    add_reference :spree_orders, :subscription
    add_reference :spree_digital_links, :subscription_item
  end
end
