module Spree
  module MaintenanceTasks
    module Upgrade
      # Revokes OAuth tokens issued for an address this installation does not
      # answer on. The API already refuses them, but a refresh that names no
      # address copies the old one, so without this a client would keep
      # refreshing a token that opens nothing instead of signing in again.
      #
      # Does nothing while no public address is set: every token would look
      # foreign.
      class RevokeOauthTokensForUnknownAddresses < Spree::MaintenanceTask
        supports_dry_run

        def collection
          return Spree::OauthAccessToken.none if Spree::Api::Oauth.application_origins.empty?

          Spree::OauthAccessToken.where(revoked_at: nil).order(:id)
        end

        def process(token)
          return tally(:kept) if Spree::Api::Oauth.resources.keys.any? { |key| Spree::Api::Oauth.audience_matches?(token, key) }
          return tally(:would_revoke) if dry_run?

          token.revoke
          tally(:revoked)
        end
      end
    end
  end
end
