module Spree
  # A person who can grant apps OAuth access on their own behalf: a staff
  # member today, a customer when the store signs agents in.
  #
  # Changing or resetting the password ends every session and every app's
  # access, as deactivating the account does. Someone who changes a password
  # because it leaked expects whoever used it to be locked out, and an app
  # connected with it would otherwise keep its token and its grant.
  #
  # Both are ended in the transaction that saves the password, while it holds
  # the account's row. A session refresh locks that row too
  # (Spree::RefreshToken#rotate!), so it either finishes first and its new
  # token is deleted here, or finds its old token already gone.
  module OauthResourceOwner
    extend ActiveSupport::Concern

    PASSWORD_COLUMNS = %w[password_digest encrypted_password].freeze

    included do
      before_update :stamp_password_change, if: :password_changing?
      after_update :end_sessions_after_password_change, if: :password_changed_on_save?
      # Nothing else ends it: a client would keep its tokens, and could still
      # exchange a code, with nobody behind them.
      after_destroy :revoke_oauth_access!
    end

    # Names the password a session was signed in with: the time it was last
    # changed, to the microsecond. A JWT carries it, so a session from before
    # a change can be told apart from one after it, even within one second.
    #
    # @return [String, nil] nil when the password was never changed, or the
    #   model has no `password_changed_at` column
    def password_version
      try(:password_changed_at)&.utc&.iso8601(6)
    end

    # Revokes the OAuth access tokens and grants issued to apps on this
    # person's behalf. Access tokens already issued are refused from the next
    # request.
    #
    # Grants go first. A code exchange locks its grant and refuses a revoked
    # one, so an exchange racing this either fails or commits its token
    # before the token sweep, which then catches it.
    #
    # @return [void]
    def revoke_oauth_access!
      owner = { resource_owner_type: self.class.polymorphic_name, resource_owner_id: id, revoked_at: nil }
      now = Time.current
      Spree::OauthAccessGrant.where(owner).update_all(revoked_at: now)
      Spree::OauthAccessToken.where(owner).update_all(revoked_at: now)
    end

    private

    # Rounded to what the column stores, so the version a JWT signed from
    # this record carries matches the one read back from the database.
    def stamp_password_change
      self.password_changed_at = Time.current.floor(6) if has_attribute?(:password_changed_at)
    end

    def end_sessions_after_password_change
      Spree::RefreshToken.revoke_all_for(self)
      revoke_oauth_access!
    end

    def password_changing?
      PASSWORD_COLUMNS.any? { |column| has_attribute?(column) && will_save_change_to_attribute?(column) }
    end

    # Either column, so a custom model on a legacy bcrypt column is covered
    # as well as one using has_secure_password.
    def password_changed_on_save?
      PASSWORD_COLUMNS.any? { |column| has_attribute?(column) && saved_change_to_attribute?(column) }
    end
  end
end
