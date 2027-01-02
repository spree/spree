class AddInitiatorAndFailureKindToSpreePayments < ActiveRecord::Migration[8.1]
  def change
    add_column :spree_payments, :initiator, :string
    add_column :spree_payments, :failure_kind, :string
  end
end
