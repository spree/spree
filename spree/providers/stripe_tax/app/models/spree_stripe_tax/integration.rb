module SpreeStripeTax
  # One restricted Stripe key per store. Every market that selects Stripe Tax
  # uses this key. Test and live are different keys, so there is no sandbox switch.
  class Integration < Spree::Integration
    preference :restricted_key, :password
    preference :logging_enabled, :boolean, default: false

    validates :preferred_restricted_key, presence: true

    def self.integration_group
      'tax'
    end

    def self.integration_name
      'Stripe Tax'
    end

    def self.connection_preferences
      %i[restricted_key]
    end

    def self.call_log?
      true
    end

    def self.logo_url
      'https://spreecommerce.org/docs/images/integrations/logos/stripe.png'
    end

    def self.description
      'Quote tax with Stripe Tax. Sales are not recorded, and you file and pay the tax yourself.'
    end

    # The connected integration a store calculates tax through, or nil.
    #
    # @param store [Spree::Store, nil]
    # @return [SpreeStripeTax::Integration, nil]
    def self.active_for(store)
      store&.integrations&.active&.find_by(type: name)
    end

    # Built on each call, so turning logging on takes effect on the next quote.
    #
    # @return [SpreeStripeTax::Client]
    def client
      SpreeStripeTax::Client.new(
        api_key: preferred_restricted_key,
        log: (method(:log_call) if preferred_logging_enabled)
      )
    end

    # Lists registrations. A calculation costs money, so the connection check
    # must not create one. A bad key or a missing permission is already a
    # fixed message on the client: Stripe's own text can quote the key.
    #
    # @return [Boolean]
    def can_connect?
      client.ping
      self.connection_error_message = nil
      true
    rescue SpreeStripeTax::RequestError => error
      self.connection_error_message = error.message
      false
    end
  end
end
