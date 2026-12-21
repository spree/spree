module Spree
  # A person who can grant apps OAuth access on their own behalf: a staff
  # member today, a customer when the store signs agents in.
  #
  # Changing or resetting the password ends every app's access, as
  # deactivating the account does. Someone who changes a password because
  # it leaked expects whoever used it to be locked out, and an app connected
  # with it would otherwise keep its token and its grant.
  module OauthResourceOwner
    extend ActiveSupport::Concern

    PASSWORD_COLUMNS = %w[password_digest encrypted_password].freeze

    included do
      after_update :revoke_oauth_access!, if: :password_changed_on_save?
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

    # Either column, so a custom model on a legacy bcrypt column is covered
    # as well as one using has_secure_password.
    def password_changed_on_save?
      PASSWORD_COLUMNS.any? { |column| has_attribute?(column) && saved_change_to_attribute?(column) }
    end
  end
end
