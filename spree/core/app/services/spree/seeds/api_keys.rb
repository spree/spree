module Spree
  module Seeds
    class ApiKeys
      prepend Spree::ServiceModule::Base
      include StoreScoped

      private

      # Setting up a store is not news to its admins, so the server-side
      # keys seeded here send no email.
      def seed(store)
        unless store.api_keys.active.publishable.where(channel_id: nil).exists?
          store.api_keys.create!(name: 'Default', key_type: 'publishable', skip_admin_notification: true)
        end

        wholesale = store.channels.find_by(code: Channels::WHOLESALE_CODE)
        if wholesale && !store.api_keys.active.publishable.where(channel: wholesale).exists?
          store.api_keys.create!(name: 'Storefront (Wholesale)', key_type: 'publishable', channel: wholesale,
                                 skip_admin_notification: true)
        end
      end
    end
  end
end
