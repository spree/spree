class AddDeletedAtToSpreeCatalogs < ActiveRecord::Migration[8.1]
  def change
    add_column :spree_catalogs, :deleted_at, :datetime
    add_index :spree_catalogs, :deleted_at
  end
end
