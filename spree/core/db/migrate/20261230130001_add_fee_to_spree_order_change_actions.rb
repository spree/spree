class AddFeeToSpreeOrderChangeActions < ActiveRecord::Migration[8.1]
  def change
    # No foreign key: a removed fee's row is gone and the action still names it.
    add_reference :spree_order_change_actions, :fee
    add_column :spree_order_change_actions, :fee_kind, :string
  end
end
