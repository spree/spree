class AddImportIdToSpreeCustomers < ActiveRecord::Migration[8.1]
  # The customers import that created an account. Saved-card linking trusts
  # such an account with the email the import gave it, since no shopper set
  # it up (docs/plans/6.2-csv-import-presets-and-order-import.md, section 3).
  def change
    return unless Spree.customer_class.present? && table_exists?(Spree.customer_class.table_name)

    add_column Spree.customer_class.table_name, :import_id, :bigint, if_not_exists: true
    add_index Spree.customer_class.table_name, :import_id, if_not_exists: true
  end
end
