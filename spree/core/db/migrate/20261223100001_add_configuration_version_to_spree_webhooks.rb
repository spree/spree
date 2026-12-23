class AddConfigurationVersionToSpreeWebhooks < ActiveRecord::Migration[8.1]
  # The endpoint's version is replaced whenever its URL or key changes or it is
  # switched back on, and each delivery keeps the one it was sent with, so an
  # answer from before can be told from one the endpoint gave as it is now.
  # Both stay empty until the first such change.
  def change
    add_column :spree_webhook_endpoints, :configuration_version, :string
    add_column :spree_webhook_deliveries, :configuration_version, :string
  end
end
