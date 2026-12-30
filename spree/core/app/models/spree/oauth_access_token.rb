module Spree
  # The credential a client sends. Its resource owner is a real user, so a
  # call carries that person's own permissions resolved fresh on every
  # request — narrowing a role or deleting the user takes effect immediately,
  # without touching the token. This is what an API key cannot do: a key is a
  # standing grant with nobody behind it.
  class OauthAccessToken < Spree.base_class
    include ::Doorkeeper::Orm::ActiveRecord::Mixins::AccessToken

    self.table_name = 'spree_oauth_access_tokens'

    has_prefix_id :oauthtok

    belongs_to :application,
               class_name: 'Spree::OauthApplication',
               optional: true

    # The store the token opens. A client read from its metadata document
    # serves every store, so the client cannot answer this.
    belongs_to :store, class_name: 'Spree::Store', optional: true

    # Includes tokens written before they recorded a store, through their client.
    scope :for_store, lambda { |store|
      where(store_id: store.id).
        or(where(store_id: nil, application_id: Spree::OauthApplication.where(store_id: store.id).select(:id)))
    }

    # Staff members' tokens that can still produce access. A customer's are
    # left out: they connect an app to their own account, not to the store.
    scope :live_for_staff, -> { where(revoked_at: nil, resource_owner_type: Spree.admin_user_class.polymorphic_name) }

    before_create -> { self.store_id ||= application&.store_id }
    before_create :refuse_refresh_of_revoked_token, if: :previous_refresh_token?

    # Reads the primary: a replica that lags would still take a token whose
    # access was just ended, and not yet know one just issued.
    def self.by_token(token)
      ActiveRecord::Base.connected_to(role: :writing) { super }
    end

    # A token written before it recorded a store takes its client's.
    def store
      store_id ? super : application&.store
    end

    # Called when a token is first used, which may be on a read that an
    # application with a replica serves from it.
    def revoke_previous_refresh_token!
      ActiveRecord::Base.connected_to(role: :writing) { super }
    end

    # Ends everything this person's connection to the client holds in the
    # token's store: every token, refreshed ones included, and any code not
    # yet exchanged. The owner is locked as a refresh locks it, so a refresh
    # racing this cannot leave a token behind.
    #
    # @return [void]
    def revoke_connection!
      owned = { application_id: application_id, resource_owner_type: resource_owner_type, resource_owner_id: resource_owner_id, revoked_at: nil }

      resource_owner.with_lock do
        now = Time.current
        Spree::OauthAccessGrant.where(owned).where(store_id: [store&.id, nil]).update_all(revoked_at: now)
        self.class.for_store(store).where(owned).update_all(revoked_at: now)
      end
    end

    private

    # Doorkeeper checks a refresh token without locking it, so a refresh can
    # pass that check, wait while a password change revokes the person's
    # tokens (Spree::OauthResourceOwner), and then issue a token the sweep
    # never saw. Locking the owner waits for that change to commit; the token
    # being replaced is then read again. A deleted owner's token is refused:
    # Doorkeeper then builds the new one with no owner at all.
    def refuse_refresh_of_revoked_token
      owner_class = resource_owner_type&.safe_constantize
      owner = owner_class&.lock&.find_by(id: resource_owner_id)
      replaced = self.class.find_by(refresh_token: previous_refresh_token)
      raise ::Doorkeeper::Errors::InvalidGrantReuse if owner.nil? || replaced.nil? || replaced.revoked?
    end
  end
end
