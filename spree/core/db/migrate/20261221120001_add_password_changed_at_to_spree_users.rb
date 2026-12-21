class AddPasswordChangedAtToSpreeUsers < ActiveRecord::Migration[8.1]
  # When a person last changed or reset their password, so a session signed
  # in before it can be refused where it would hand out lasting access, such
  # as connecting an app over OAuth (see Spree::OauthResourceOwner).
  def change
    %i[spree_admin_users spree_customers].each do |table|
      add_column table, :password_changed_at, :datetime unless column_exists?(table, :password_changed_at)
    end
  end
end
