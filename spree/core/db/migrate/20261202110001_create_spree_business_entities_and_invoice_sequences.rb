class CreateSpreeBusinessEntitiesAndInvoiceSequences < ActiveRecord::Migration[8.1]
  # The store's legal identity and its invoice numbering
  # (docs/plans/6.1-invoices-and-receipts.md, Decisions 12 and 13).
  def change
    create_table :spree_business_entities do |t|
      t.references :store, null: false, index: false
      t.references :address
      t.string :name, null: false
      t.string :registration_number
      t.boolean :default, null: false, default: false

      if t.respond_to?(:jsonb)
        t.jsonb :preferences
        t.jsonb :metadata
      else
        t.json :preferences
        t.json :metadata
      end

      t.timestamps
    end
    add_index :spree_business_entities, [:store_id, :default]

    add_reference :spree_markets, :business_entity

    # One counter per entity, kind and period. Its row is locked and advanced
    # inside the transaction that saves the invoice, so no number is skipped.
    create_table :spree_invoice_sequences do |t|
      t.references :business_entity, null: false, index: false
      t.string :kind, null: false
      # Empty for a series that never restarts.
      t.string :period, null: false
      t.bigint :value, null: false, default: 0

      t.timestamps
    end
    add_index :spree_invoice_sequences, [:business_entity_id, :kind, :period], unique: true,
                                                                               name: 'idx_spree_invoice_sequences_on_entity_kind_period'
  end
end
