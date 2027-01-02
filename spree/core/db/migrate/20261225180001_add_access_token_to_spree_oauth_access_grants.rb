# Remembers the token a code was exchanged for, so that Doorkeeper revokes it
# when someone presents the same code again (RFC 6749 §4.1.2).
class AddAccessTokenToSpreeOauthAccessGrants < ActiveRecord::Migration[8.1]
  def change
    add_reference :spree_oauth_access_grants, :access_token, index: true, if_not_exists: true
  end
end
