class AddStoreCreditToSpreeSellerTransfers < ActiveRecord::Migration[8.1]
  def change
    # The store credit that caused a reversal, when a refund was given as
    # credit and wrote no refund row. Unique for the same reason the refund
    # is: one credit takes the earning back once.
    add_reference :spree_seller_transfers, :store_credit, index: false
    add_index :spree_seller_transfers, :store_credit_id, unique: true, name: 'index_seller_transfers_on_store_credit'
  end
end
