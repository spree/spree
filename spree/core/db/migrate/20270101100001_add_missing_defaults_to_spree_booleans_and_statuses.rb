class AddMissingDefaultsToSpreeBooleansAndStatuses < ActiveRecord::Migration[8.1]
  # Booleans, and every status whose starting value is harmless. The others keep
  # no default, so that whoever writes the row has to say it, such as the
  # `completed` of a refund. Existing rows do not change.
  DEFAULTS = {
    spree_carts: { accept_marketing: false },
    spree_channels: { active: true },
    spree_custom_field_definitions: { searchable: false, sortable: false },
    spree_customers: { accepts_email_marketing: false },
    spree_delivery_method_rules: { active: true },
    spree_order_routing_rules: { active: true },
    spree_orders: { store_owner_notification_delivered: false },
    spree_variants: { preorderable: false },

    spree_claims: { status: 'open' },
    spree_data_requests: { status: 'pending' },
    spree_deliveries: { status: 'pending' },
    spree_exchanges: { status: 'requested' },
    spree_fulfillments: { status: 'unfulfilled' },
    spree_import_rows: { status: 'pending' },
    spree_imports: { status: 'pending' },
    spree_invitations: { status: 'pending' },
    spree_invoice_requests: { status: 'open' },
    spree_maintenance_task_runs: { status: 'enqueued' },
    spree_order_changes: { status: 'pending' },
    spree_payment_sessions: { status: 'pending' },
    spree_payment_setup_sessions: { status: 'pending' },
    spree_payments: { status: 'checkout' },
    spree_product_submissions: { status: 'pending' },
    spree_purchase_orders: { status: 'draft' },
    spree_returns: { status: 'requested' },
    spree_seller_payouts: { status: 'pending' },
    spree_seller_requirement_submissions: { status: 'pending' },
    spree_seller_transfers: { status: 'pending' },
    spree_sellers: { status: 'pending' },
    spree_stock_transfers: { status: 'draft' },
    spree_tax_exemption_certificates: { status: 'pending' }
  }.freeze

  def change
    DEFAULTS.each do |table, defaults|
      defaults.each { |column, default| change_column_default table, column, from: nil, to: default }
    end
  end
end
