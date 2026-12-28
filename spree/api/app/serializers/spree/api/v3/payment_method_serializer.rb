module Spree
  module Api
    module V3
      class PaymentMethodSerializer < BaseSerializer
        typelize name: :string, description: [:string, nullable: true],
                 type: [:string, comment: 'Payment method type. Built-in: check, store_credit, custom_payment_source_method, bogus (test only); ' \
                                          'payment provider gems register their own, for example stripe.'],
                 session_required: :boolean, source_required: :boolean,
                 public_preferences: [
                   'Record<string, unknown>',
                   comment: 'Configuration the storefront needs to load this method, such as a Stripe publishable key. ' \
                            'Each provider decides which of its preferences are public; most have none.'
                 ]

        attributes :name, :description

        attribute :type do |payment_method|
          payment_method.class.api_type
        end

        attribute :session_required, &:session_required?

        attribute :source_required, &:source_required?

        attribute :public_preferences, &:public_preferences

        # Only what the method offers to AI agents now, never every handler its provider can declare.
        many :agent_payment_handlers, source: proc { offered_agent_payment_handlers },
                                      resource: proc { Spree.api.agent_payment_handler_serializer }

        expandable_custom_fields
      end
    end
  end
end
