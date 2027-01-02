class AddSecretPreferencesToSpreeStores < ActiveRecord::Migration[8.1]
  # A store's secrets, such as the private key it signs requests to AI agents
  # with, encrypted apart from its other preferences (see Spree::SecretPreferences).
  def change
    add_column :spree_stores, :secret_preferences, :text unless column_exists?(:spree_stores, :secret_preferences)
  end
end
