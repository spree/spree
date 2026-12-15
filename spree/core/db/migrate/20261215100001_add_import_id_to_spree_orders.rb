class AddImportIdToSpreeOrders < ActiveRecord::Migration[8.1]
  # The import that wrote a historical order. Imported orders are refused
  # post-sale actions, reported apart and removed by reverting their import
  # (docs/plans/6.2-csv-import-presets-and-order-import.md).
  def change
    add_column :spree_orders, :import_id, :bigint
    add_index :spree_orders, :import_id
  end
end
