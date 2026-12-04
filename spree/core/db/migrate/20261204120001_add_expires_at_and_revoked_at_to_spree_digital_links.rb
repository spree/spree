class AddExpiresAtAndRevokedAtToSpreeDigitalLinks < ActiveRecord::Migration[8.1]
  def change
    add_column :spree_digital_links, :expires_at, :datetime
    add_column :spree_digital_links, :revoked_at, :datetime
  end
end
