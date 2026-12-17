class AddSellerAdditionsToSpreeOptionTypes < ActiveRecord::Migration[8.1]
  # Which seller added an option type or value to the marketplace's shared
  # list (null for staff), and how many values one import has added, so a
  # wrongly mapped column cannot fill the list (docs/plans/6.2-seller-permissions.md).
  def change
    add_column :spree_option_types, :added_by_seller_id, :bigint
    add_index :spree_option_types, :added_by_seller_id

    add_column :spree_option_values, :added_by_seller_id, :bigint
    add_index :spree_option_values, :added_by_seller_id

    add_column :spree_imports, :added_option_values_count, :integer, null: false, default: 0
  end
end
