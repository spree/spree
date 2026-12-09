module Spree
  module Seeds
    class AllowedOrigins
      prepend Spree::ServiceModule::Base
      include StoreScoped

      private

      # Only for local development. Elsewhere a loopback origin would let any
      # page served from the user's own machine sign in to the dashboard and
      # be named as a storefront redirect.
      def seed(store)
        return unless Rails.env.development?

        store.allowed_origins.find_or_create_by!(origin: 'http://localhost')
      end
    end
  end
end
