class AddCustomerProfileAttachedToSpreePaymentSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :spree_payment_sessions, :customer_profile_attached, :boolean, null: false, default: true
  end
end
