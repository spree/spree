module Spree
  module Emails
    module Samples
      class EmailConfirmation < Base
        def variables
          {
            confirmation_url: placeholder_url('account/confirm-email'),
            expires_at: Spree::Config.customer_email_confirmation_expires_in.minutes.from_now.iso8601
          }
        end
      end
    end
  end
end
