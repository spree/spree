class AddStatusToSpreeVariants < ActiveRecord::Migration[8.1]
  def change
    # Every variant that exists before this was on sale, so the column arrives
    # filled with `active`: Postgres and MySQL apply a default to existing rows
    # without rewriting the table, so no row is ever without a status for the
    # code that reads it.
    add_column :spree_variants, :status, :string, null: false, default: 'active'

    # No database default afterwards: the status is set by whatever creates
    # the row — `active` for a first-party variant through the attribute
    # default, `draft` for a seller's offer through the seller branch
    # (docs/plans/6.0-seller-master-catalog-listings.md, Decision 3).
    change_column_default :spree_variants, :status, from: 'active', to: nil

    add_index :spree_variants, [:product_id, :status]
  end
end
