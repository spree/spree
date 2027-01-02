module Spree
  module Seeds
    # Members of the Wholesale group get wholesale prices. Whether a business
    # may buy at all is the company activation policy's answer, never a group's.
    class CustomerGroups
      prepend Spree::ServiceModule::Base
      include StoreScoped

      WHOLESALE_NAME = 'Wholesale'.freeze

      private

      def seed(store)
        store.customer_groups.find_or_create_by!(name: WHOLESALE_NAME)
      end
    end
  end
end
