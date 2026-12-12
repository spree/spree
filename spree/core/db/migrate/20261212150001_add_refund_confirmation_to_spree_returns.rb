class AddRefundConfirmationToSpreeReturns < ActiveRecord::Migration[8.1]
  # Whether return.refund_confirmed is still waiting for the provider to
  # answer a refund ('awaiting') or has been published ('published'), so it
  # is published once, and a webhook retry can still publish it (V-3909).
  def change
    add_column :spree_returns, :refund_confirmation, :string
  end
end
