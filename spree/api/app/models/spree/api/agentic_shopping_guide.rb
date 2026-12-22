module Spree
  module Api
    # What a merchant still has to do before shoppers' AI agents can browse
    # the store and pay in it, step by step.
    class AgenticShoppingGuide
      STEPS = %w[storefront agent_address shopper_information payment try_it].freeze
      STATUSES = %w[done needs_action optional].freeze
      UPGRADE_GUIDE_URL = 'https://spreecommerce.org/docs/developer/upgrades/6.1-to-6.2' \
                          '#shoppers-assistants-reach-your-store-through-the-storefront'.freeze

      # @!attribute requirements [Array<Spree::AgentPayments::Requirement>] what is missing
      Step = Data.define(:key, :status, :requirements)

      # @!attribute requirements [Array<Spree::AgentPayments::Requirement>] everything its provider reports, met or not
      PaymentMethodSetup = Data.define(:payment_method, :status, :requirements)

      # @param store [Spree::Store]
      # @param refresh [Boolean] checks the storefront again instead of reading the kept answer
      def initialize(store, refresh: false)
        @store = store
        @refresh = refresh
      end

      # @return [String, nil] the address agents reach the store at, nil without a storefront URL
      def agent_address
        AgentDiscovery.address(@store)
      end

      # @return [Time, nil] when the storefront was last asked, nil without a storefront URL
      def checked_at
        discovery&.checked_at
      end

      # @return [Array<Step>]
      def steps
        [storefront_step, agent_address_step, shopper_information_step, payment_step, try_it_step]
      end

      # The methods the storefront offers, each with its setup for agents.
      # Asks every provider that supports agent payments what it still needs.
      #
      # @return [Array<PaymentMethodSetup>]
      def payment_methods
        @payment_methods ||= @store.payment_methods.storefront_visible.active.reject(&:store_credit?).map do |payment_method|
          requirements = payment_method.agent_payments_supported? ? payment_method.checked_agent_payment_requirements : []
          PaymentMethodSetup.new(payment_method: payment_method, status: payment_status(payment_method, requirements), requirements: requirements)
        end
      end

      private

      def storefront_step
        step('storefront', missing: agent_address ? [] : ['storefront_url_missing'])
      end

      def agent_address_step
        step('agent_address', missing: [agent_address ? discovery.problem : 'storefront_url_missing'].compact)
      end

      def shopper_information_step
        missing = []
        missing << 'policies_missing' unless @store.policies.any?(&:with_body?)
        missing << 'delivery_methods_missing' unless @store.delivery_methods.storefront_visible.exists?
        step('shopper_information', missing: missing, status: 'optional')
      end

      def payment_step
        statuses = payment_methods.map(&:status)
        # A store whose methods agents cannot pay with has nothing to set up:
        # buyers finish on the storefront's checkout.
        status = %w[needs_action done].find { |candidate| statuses.include?(candidate) } || 'optional'
        Step.new(key: 'payment', status: status, requirements: [])
      end

      def try_it_step
        Step.new(key: 'try_it', status: 'optional', requirements: [])
      end

      # @param status [String] the step's status while something is missing
      def step(key, missing:, status: 'needs_action')
        requirements = missing.map do |code|
          Spree::AgentPayments::Requirement.new(
            code: code,
            status: status == 'optional' ? 'optional' : 'unmet',
            message: I18n.t(code, scope: 'spree.api.agentic_shopping'),
            url: (UPGRADE_GUIDE_URL if code == 'agent_routes_missing')
          )
        end
        Step.new(key: key, status: requirements.empty? ? 'done' : status, requirements: requirements)
      end

      def payment_status(payment_method, requirements)
        return 'optional' unless payment_method.agent_payments_supported?

        payment_method.agent_payments_enabled? && requirements.none?(&:blocking?) ? 'done' : 'needs_action'
      end

      def discovery
        return unless agent_address

        @discovery ||= AgentDiscovery.new(@store).check(refresh: @refresh)
      end
    end
  end
end
