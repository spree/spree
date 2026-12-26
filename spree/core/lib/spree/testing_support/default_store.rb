module Spree
  module TestingSupport
    # The store the specs share. See testing_support/store.rb, which has it in
    # place before every spec file.
    module DefaultStore
      module_function

      # @return [Spree::Store] the default store, created if there is none yet
      def find_or_create_default_store
        # In English, whatever locale an earlier example left behind.
        Spree::Store.default || I18n.with_locale(:en) { Spree::Events.disable { create_default_store } }
      end

      def create_default_store
        Spree::Store.create!(
          default: true,
          name: 'Spree Test Store',
          code: "spree_#{Spree::Store.unscoped.count + 1}",
          url: 'www.example.com',
          mail_from_address: 'no-reply@example.com',
          customer_support_email: 'support@example.com',
          new_order_notifications_email: 'store-owner@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: 'en',
          facebook: 'spreecommerce',
          twitter: 'spreecommerce',
          instagram: 'spreecommerce',
          meta_description: 'Sample store description.'
        )
      end
    end
  end
end
