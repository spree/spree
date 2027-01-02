class AddClientIdMetadataToSpreeOauthApplications < ActiveRecord::Migration[8.1]
  # When a client was first read from its own metadata document. Null for a
  # client the merchant registered. Doorkeeper fixes the column's name.
  def change
    add_column :spree_oauth_applications, :client_id_metadata_materialized_at, :datetime
  end
end
