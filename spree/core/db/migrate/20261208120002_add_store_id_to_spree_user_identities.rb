# A customer's OAuth identity belongs to the customer's store, so one social
# account can hold a customer in each store; a staff identity keeps a NULL
# store (docs/plans/6.1-store-owned-customers.md). The upgrade step
# `assign_customer_stores` fills the store of existing customer identities.
#
# The column and index match the ones the hosted multi-tenant gem adds, and
# each change is made only when it is missing.
class AddStoreIdToSpreeUserIdentities < ActiveRecord::Migration[8.1]
  INDEX_NAME = 'index_spree_user_identities_on_provider_uid_user_type_store'.freeze

  def up
    add_column :spree_user_identities, :store_id, :bigint unless column_exists?(:spree_user_identities, :store_id)
    add_index :spree_user_identities, :store_id unless index_exists?(:spree_user_identities, :store_id)

    remove_index :spree_user_identities, name: 'index_spree_user_identities_on_provider_uid_user_type', if_exists: true

    return if index_name_exists?(:spree_user_identities, INDEX_NAME)

    # Only PostgreSQL can count NULLs as equal in a unique index, which keeps
    # staff identities unique there; the model validation covers the others.
    options = { name: INDEX_NAME, unique: true }
    options[:nulls_not_distinct] = true if connection.adapter_name.match?(/postg/i)
    add_index :spree_user_identities, %i[provider uid user_type store_id], **options
  end

  def down
    remove_index :spree_user_identities, name: INDEX_NAME, if_exists: true
    unless index_exists?(:spree_user_identities, %i[provider uid user_type])
      add_index :spree_user_identities, %i[provider uid user_type],
                name: 'index_spree_user_identities_on_provider_uid_user_type', unique: true
    end
    remove_index :spree_user_identities, :store_id, if_exists: true
    remove_column :spree_user_identities, :store_id, if_exists: true
  end
end
