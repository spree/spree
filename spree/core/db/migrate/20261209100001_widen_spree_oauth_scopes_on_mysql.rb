class WidenSpreeOauthScopesOnMysql < ActiveRecord::Migration[8.1]
  # A grant naming the whole permission catalog runs past 800 characters, and
  # MySQL caps a string at 255; PostgreSQL and SQLite set no limit. Widened
  # rather than made TEXT to keep the '' default and, on a utf8mb4 or utf8mb3
  # column, to alter in place (a latin1 column still copies the table).
  def up
    return unless mysql?

    change_column :spree_oauth_applications, :scopes, :string, limit: 4000, null: false, default: ''
    change_column :spree_oauth_access_grants, :scopes, :string, limit: 4000, null: false, default: ''
    change_column :spree_oauth_access_tokens, :scopes, :string, limit: 4000
  end

  # Fails while any row holds more than 255 characters.
  def down
    return unless mysql?

    change_column :spree_oauth_applications, :scopes, :string, null: false, default: ''
    change_column :spree_oauth_access_grants, :scopes, :string, null: false, default: ''
    change_column :spree_oauth_access_tokens, :scopes, :string
  end

  private

  # This migration's own connection, which is not the primary one when Spree's
  # tables live in a separate database.
  def mysql?
    connection.adapter_name.match?(/mysql|trilogy/i)
  end
end
