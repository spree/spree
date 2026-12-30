module SpreeKlaviyo
  # `customers.anonymize.after_anonymize` handler: asks the active Klaviyo
  # integrations of the customer's store to unsubscribe the person at once
  # and delete their profile later. Another store's account belongs to that
  # store's own customer, even under the same email.
  #
  # The unsubscribe is sent here as well as from the erased subscriptions,
  # because a deleted subscription's event names the store the erasure ran
  # in, not the one the subscription belonged to.
  class RequestProfileDeletion
    # Later than an unsubscribe can still be retrying (20 minutes), so the
    # erasure's unsubscribes reach Klaviyo before the profile is gone.
    DELAY = 30.minutes

    # @param workflow [Spree::Customers::Anonymize]
    def call(workflow)
      email = workflow.original_email
      # Erasing someone already erased has nothing left to send.
      return if SpreeKlaviyo::BaseJob.tombstone?(email)

      integrations = Spree::Integrations::Klaviyo.active.where(store_id: workflow.customer.store_id).to_a
      jobs = integrations.flat_map do |integration|
        [SpreeKlaviyo::UpdateSubscriptionJob.new(integration, email, subscribed: false),
         SpreeKlaviyo::DeleteProfileJob.new(integration, email).set(wait: DELAY)]
      end
      ActiveJob.perform_all_later(jobs)
    end
  end
end
