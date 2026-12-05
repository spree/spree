class ChangeSpreeTaxIdentifiersUniqueIndex < ActiveRecord::Migration[8.1]
  # A business entity holds one EU VAT number per country, so an owner may
  # hold several numbers of one kind (docs/plans/6.1-invoices-and-receipts.md,
  # Decision 20). The same number twice is still refused here; one per kind,
  # and one per country for a business entity, are the model's rules.
  def change
    add_index :spree_tax_identifiers, [:owner_type, :owner_id, :kind, :value],
              unique: true, name: 'index_spree_tax_identifiers_on_owner_kind_and_value'
    remove_index :spree_tax_identifiers, column: [:owner_type, :owner_id, :kind],
                                         unique: true, name: 'index_spree_tax_identifiers_on_owner_and_kind'
  end
end
