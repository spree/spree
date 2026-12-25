class AddStoreCreditToSpreeSellerTransfers < ActiveRecord::Migration[8.1]
  def change
    # Which store credit caused a reversal, when a return, claim or exchange
    # gave the money back as credit rather than through a refund. The
    # reversal's natural key, as `refund_id` is for a refund.
    add_reference :spree_seller_transfers, :store_credit, index: false

    add_index :spree_seller_transfers, :store_credit_id, unique: true, name: 'index_seller_transfers_on_store_credit'
  end
end
