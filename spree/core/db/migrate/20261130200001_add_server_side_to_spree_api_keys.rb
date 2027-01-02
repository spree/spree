class AddServerSideToSpreeApiKeys < ActiveRecord::Migration[8.1]
  def change
    # Existing keys stay off: one may already be in a browser or an app. New
    # keys are server-side unless created otherwise.
    add_column :spree_api_keys, :server_side, :boolean, default: false, null: false
    change_column_default :spree_api_keys, :server_side, from: false, to: true
  end
end
