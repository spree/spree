module SpreeKlaviyo
  # Keeps a customer's Klaviyo profile current.
  class CustomerSubscriber < Spree::Subscriber
    subscribes_to 'user.created', 'user.updated'

    def handle(event)
      customer = Spree.customer_class.find_by_prefix_id(event.payload['id'])
      return unless customer&.store

      integration = Spree::Integrations::Klaviyo.active_for(customer.store)
      return unless integration

      SpreeKlaviyo::SyncProfileJob.perform_later(integration, customer)
    end
  end
end
