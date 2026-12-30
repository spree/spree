# A client read from its metadata document serves every store, so it has no
# store of its own: the grant and the token record which one was approved.
class AddStoreToSpreeOauthGrantsAndTokens < ActiveRecord::Migration[8.1]
  def change
    change_column_null :spree_oauth_applications, :store_id, true
    add_reference :spree_oauth_access_grants, :store, index: true, if_not_exists: true
    add_reference :spree_oauth_access_tokens, :store, index: true, if_not_exists: true
  end
end
