class AddEarlierRefundsPendingToSpreeSellerTransfers < ActiveRecord::Migration[8.1]
  def change
    # True from the moment an earning is written until what was refunded
    # before it has been taken back. False on every earning that exists
    # already, which settled without that step.
    add_column :spree_seller_transfers, :earlier_refunds_pending, :boolean, default: false, null: false
  end
end
