class ChangeSpreeTaxIdentifiersUniqueIndex < ActiveRecord::Migration[8.1]
  ONE_PER_KIND_INDEX = 'index_spree_tax_identifiers_on_owner_and_kind'.freeze
  NUMBER_INDEX = 'index_spree_tax_identifiers_on_owner_kind_and_value'.freeze

  # A business entity holds one EU VAT number per country, so it may hold
  # several numbers of one kind (docs/plans/6.1-invoices-and-receipts.md,
  # Decision 20). Every other owner still holds one per kind, and nobody holds
  # the same number twice.
  def up
    add_index :spree_tax_identifiers, [:owner_type, :owner_id, :kind, :value], unique: true, name: NUMBER_INDEX
    remove_index :spree_tax_identifiers, name: ONE_PER_KIND_INDEX

    # Only PostgreSQL and SQLite have partial indexes. MySQL and MariaDB index
    # a stored generated column that is empty for a business entity's rows,
    # and NULLs never collide there.
    if Spree.mysql?
      execute <<~SQL.squish
        ALTER TABLE spree_tax_identifiers
        ADD COLUMN single_kind VARCHAR(255)
        AS (IF(owner_type = 'Spree::BusinessEntity', NULL, kind)) STORED
      SQL
      add_index :spree_tax_identifiers, [:owner_type, :owner_id, :single_kind], unique: true, name: ONE_PER_KIND_INDEX
    else
      add_index :spree_tax_identifiers, [:owner_type, :owner_id, :kind],
                unique: true, where: "owner_type <> 'Spree::BusinessEntity'", name: ONE_PER_KIND_INDEX
    end
  end

  def down
    remove_index :spree_tax_identifiers, name: ONE_PER_KIND_INDEX
    remove_column :spree_tax_identifiers, :single_kind if Spree.mysql?
    add_index :spree_tax_identifiers, [:owner_type, :owner_id, :kind], unique: true, name: ONE_PER_KIND_INDEX
    remove_index :spree_tax_identifiers, name: NUMBER_INDEX
  end
end
