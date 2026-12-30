class AddStatusToSpreeCompanies < ActiveRecord::Migration[8.1]
  def up
    # The default marks the companies that exist already as active, as they
    # have been trading. It is dropped after: whoever creates a company sets
    # its status.
    add_column :spree_companies, :status, :string, null: false, default: 'active'
    change_column_default :spree_companies, :status, from: 'active', to: nil
    add_index :spree_companies, :status
  end

  def down
    remove_index :spree_companies, :status
    remove_column :spree_companies, :status
  end
end
