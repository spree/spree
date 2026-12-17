module SpreeAvalara
  # Run after the integration is created, so a seeding failure cannot fail the
  # request that already saved it.
  class SeedExemptionReasonsJob < BaseJob
    # Safe to replay: seeding finds each reason by code or name before creating
    # it, so a retry after a concurrent seed finds the row it collided with.
    retry_on StandardError, wait: :polynomially_longer, attempts: 5
    # Must come after `retry_on StandardError` so DeserializationError lands in discard.
    discard_on ActiveJob::DeserializationError

    def perform(store_id)
      store = Spree::Store.find_by(id: store_id)
      return if store.nil?

      SpreeAvalara::SeedExemptionReasons.call(store: store)
    end
  end
end
