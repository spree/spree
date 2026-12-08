# Customers belong to a store (docs/plans/6.1-store-owned-customers.md).
#
# The column stays nullable until every row has a store: the upgrade step
# `assign_customer_stores` fills it, never this migration, and Spree 6.4
# makes it required. A hosted database stamped by the multi-tenant gem
# already has the column and a per-store email index, so each change is
# made only when it is missing.
class AddStoreIdToSpreeCustomers < ActiveRecord::Migration[8.1]
  def up
    table = Spree.customer_class.table_name

    add_column table, :store_id, :bigint unless column_exists?(table, :store_id)

    # The same email may now hold an account in each store.
    connection.indexes(table).select { |index| index.unique && index.columns == ['email'] }.each do |index|
      remove_index table, name: index.name
    end

    add_index table, %i[store_id email], unique: true unless per_store_email_index?(table)
  end

  def down
    table = Spree.customer_class.table_name

    remove_index table, %i[store_id email], if_exists: true
    add_index table, :email, unique: true unless index_exists?(table, :email, unique: true)
    remove_column table, :store_id, if_exists: true
  end

  private

  def per_store_email_index?(table)
    connection.indexes(table).any? do |index|
      index.unique && index.columns.is_a?(Array) && index.columns.sort == %w[email store_id] && index.where.blank?
    end
  end
end
