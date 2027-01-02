class AddCustomerChangedAtToSpreeTaxIdentifiers < ActiveRecord::Migration[8.1]
  def change
    # When a member of the company last changed the number from the storefront,
    # so staff can tell it from one they entered. Empty once staff change it.
    add_column :spree_tax_identifiers, :customer_changed_at, :datetime
  end
end
