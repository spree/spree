module Spree
  module Seeds
    class ApiKeys
      prepend Spree::ServiceModule::Base
      include StoreScoped

      # The key shoppers' AI agents are given. Not server-side: it is
      # published, and a server-side key lets its holder name the buyer's
      # address. Also called by the 6.1 to 6.2 upgrade step.
      # @param store [Spree::Store]
      # @return [Spree::ApiKey, nil] nil while the store has no active Agentic channel
      def self.agentic(store)
        return if store.agentic_channel.nil?

        store.agentic_api_key ||
          store.api_keys.create!(name: free_agentic_name(store), key_type: 'publishable', channel: store.agentic_channel,
                                 server_side: false, skip_admin_notification: true)
      end

      # Key names are unique among a store's active keys, whatever their case.
      def self.free_agentic_name(store)
        taken = store.api_keys.active.pluck(:name).to_set(&:downcase)
        name = 'Agentic'
        number = 1
        name = "Agentic #{number += 1}" while taken.include?(name.downcase)
        name
      end
      private_class_method :free_agentic_name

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

        self.class.agentic(store)
      end
    end
  end
end
