class AddPasswordChangedAtToSpreeUsers < ActiveRecord::Migration[8.1]
  # When a person last changed or reset their password, so a session signed
  # in before it can be refused where it would hand out lasting access, such
  # as connecting an app over OAuth (see Spree::OauthResourceOwner). Added to
  # the tables the configured admin and customer models use, which an app
  # may have pointed at its own.
  def change
    [Spree.admin_user_class, Spree.customer_class].compact.map(&:table_name).uniq.each do |table|
      next unless table_exists?(table)

      add_column table, :password_changed_at, :datetime, precision: 6 unless column_exists?(table, :password_changed_at)
    end
  end
end
