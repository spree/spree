# frozen_string_literal: true

module Spree
  # Delivers mail whose arguments carry a live credential, such as a password
  # reset or data request confirmation token, without printing the arguments
  # in the Active Job log.
  #
  # A mailer opts in with:
  #
  #   self.delivery_job = Spree::CredentialMailDeliveryJob
  class CredentialMailDeliveryJob < ActionMailer::MailDeliveryJob
    self.log_arguments = false
  end
end
