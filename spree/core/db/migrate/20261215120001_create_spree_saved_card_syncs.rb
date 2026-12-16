class CreateSpreeSavedCardSyncs < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_saved_card_syncs do |t|
      t.references :store, null: false, index: false
      t.references :payment_method, null: false, index: false
      t.references :user, index: false
      t.string :status, null: false
      t.datetime :since
      t.string :cursor
      t.integer :matched_customers_count, null: false, default: 0
      t.integer :linked_cards_count, null: false, default: 0
      t.integer :skipped_cards_count, null: false, default: 0
      t.integer :unmatched_customers_count, null: false, default: 0
      if t.respond_to?(:jsonb)
        t.jsonb :unmatched_customers
      else
        t.json :unmatched_customers
      end
      t.text :error_message
      t.datetime :started_at
      t.datetime :completed_at

      t.timestamps null: false
    end
    add_index :spree_saved_card_syncs, [:payment_method_id, :created_at]
    add_index :spree_saved_card_syncs, [:store_id, :status]
  end
end
