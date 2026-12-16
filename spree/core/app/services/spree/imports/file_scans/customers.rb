module Spree
  module Imports
    module FileScans
      # Preflight for a customers file: customers are matched on their email.
      class Customers < Spree::Imports::FileScan
        protected

        def key_field
          'email'
        end

        def count_existing(emails)
          Spree.customer_class.where(email: emails).count
        end
      end
    end
  end
end
