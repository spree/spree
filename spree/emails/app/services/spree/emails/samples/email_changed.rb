module Spree
  module Emails
    module Samples
      class EmailChanged < Base
        def variables
          {
            customer: data(Spree.customer_class.new(first_name: 'Jane', last_name: 'Doe', email: 'jane.doe@example.com'),
                           Spree::Emails::CustomerSerializer),
            previous_email: 'jane@example.com'
          }
        end
      end
    end
  end
end
