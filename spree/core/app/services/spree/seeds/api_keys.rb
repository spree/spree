module Spree
  module Seeds
    class ApiKeys
      prepend Spree::ServiceModule::Base
      include StoreScoped

      private

      def seed(store)
        store.ensure_publishable_api_key
      end
    end
  end
end
