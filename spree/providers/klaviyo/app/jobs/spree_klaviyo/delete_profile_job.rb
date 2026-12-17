module SpreeKlaviyo
  # Requests the deletion of a person's Klaviyo profile after an erasure,
  # unless another store's customer shares that profile.
  class DeleteProfileJob < BaseJob
    # @param integration [Spree::Integrations::Klaviyo]
    # @param email [String] the address from before the erasure
    def perform(integration, email)
      return if tombstone?(email)
      # Checked when the job runs, so an account opened since the erasure counts.
      return if integration.profile_shared_with_another_customer?(email)

      integration.request_profile_deletion(email)
    end
  end
end
