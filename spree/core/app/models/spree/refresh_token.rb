module Spree
  class RefreshToken < Spree.base_class
    # The password changed between checking it and starting the session.
    class CredentialsChanged < StandardError; end

    has_prefix_id :rt

    belongs_to :user, polymorphic: true

    has_secure_token :token

    # Personal data. Rows written before encryption was enabled stay readable
    # and are encrypted when the token next rotates.
    encrypts :ip_address, support_unencrypted_data: true if ActiveRecord::Encryption.config.has_primary_key?

    validates :user, :expires_at, presence: true
    # On create only: rows minted before the column exists keep their NULL and
    # stay loadable (they are simply unredeemable), while nothing new is born
    # without the surface it belongs to.
    validates :audience, presence: true, on: :create

    # Starting a session and refreshing one both create a row.
    after_create :record_user_activity

    scope :active, -> { where('expires_at > ?', Time.current) }
    scope :expired, -> { where('expires_at <= ?', Time.current) }

    # Tokens minted for one API surface. Always narrow a refresh lookup with
    # this — a token is only redeemable on the surface that issued it.
    scope :for_audience, ->(audience) { where(audience: audience) }

    def expired?
      expires_at <= Time.current
    end

    # Each refresh replaces the row, so its creation is the session's last use.
    # @return [ActiveSupport::TimeWithZone]
    def last_active_at
      created_at
    end

    # Rotate: consume this token and create a new one.
    #
    # The row is deleted before its replacement is created, inside one
    # transaction. A token revoked or rotated by another request meanwhile
    # deletes nothing, so a refresh already under way when the account was
    # signed out cannot mint a new session. The account's row is locked
    # first, so a rotation and an update that revokes the account's tokens
    # (a staff email change) run one after the other: the revocation never
    # misses a replacement committed while it ran.
    #
    # @return [Spree::RefreshToken, nil] the new token, or nil when this one
    #   was already consumed
    def rotate!(request_env: {})
      new_token = nil
      transaction do
        user.lock!
        raise ActiveRecord::Rollback unless self.class.where(id: id).delete_all == 1

        new_token = self.class.create!(
          user: user,
          audience: audience,
          expires_at: self.class.default_expiry.from_now,
          ip_address: request_env[:ip_address] || ip_address,
          user_agent: request_env[:user_agent] || user_agent
        )
      end
      new_token
    end

    # Create a refresh token for a user.
    #
    # @param user [Object] the principal the token authenticates
    # @param audience [String] the API surface the token may be redeemed on
    #   (`Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN` and friends).
    #   Required: every redemption path narrows by audience, so an unstamped
    #   token authenticates a login and then fails its first refresh.
    # @param request_env [Hash]
    # @return [Spree::RefreshToken]
    # @raise [CredentialsChanged] when the password changed after +user+ was
    #   authenticated
    #
    # The account's row is locked first, as in {#rotate!}. A password change
    # that commits before then is caught here, since +user+ still holds the
    # password the caller checked; one that commits after deletes this token
    # (Spree::OauthResourceOwner).
    def self.create_for(user, audience:, request_env: {})
      transaction do
        authenticated_version = user.try(:password_version)
        user.lock!
        raise CredentialsChanged if user.try(:password_version) != authenticated_version

        create!(
          user: user,
          audience: audience,
          expires_at: default_expiry.from_now,
          ip_address: request_env[:ip_address],
          user_agent: request_env[:user_agent]
        )
      end
    end

    # Revoke all refresh tokens for a user (e.g., on password change)
    def self.revoke_all_for(user)
      where(user: user).delete_all
    end

    # Clean up expired tokens
    def self.cleanup_expired!
      expired.delete_all
    end

    def self.default_expiry
      Spree::Api::Config[:refresh_token_expiry].seconds
    rescue StandardError
      30.days
    end

    private

    # Outlives the session itself, which signing out deletes. Skips callbacks
    # and +updated_at+: activity is not an edit to the account, and an older
    # session committing last never moves it back. Users without the column
    # (customers, custom admin classes) are left alone.
    def record_user_activity
      return unless user.has_attribute?(:last_active_at)

      stale = user.class.where(id: user.id).where('last_active_at IS NULL OR last_active_at < ?', created_at)
      stale.update_all(last_active_at: created_at)
    end
  end
end
