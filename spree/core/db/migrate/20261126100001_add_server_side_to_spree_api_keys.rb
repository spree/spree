class AddServerSideToSpreeApiKeys < ActiveRecord::Migration[8.1]
  def change
    add_column :spree_api_keys, :server_side, :boolean, default: false, null: false
  end
end
