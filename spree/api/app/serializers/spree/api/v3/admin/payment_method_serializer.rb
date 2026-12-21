module Spree
  module Api
    module V3
      module Admin
        class PaymentMethodSerializer < V3::PaymentMethodSerializer
          typelize active: :boolean,
                   capture_method: "'checkout' | 'on_dispatch' | 'manual' | null",
                   resolved_capture_method: "'checkout' | 'on_dispatch' | 'manual'",
                   storefront_visible: :boolean,
                   unattended_payments_supported: [
                     :boolean,
                     comment: 'Whether the method can charge a saved payment source with no buyer present, ' \
                              'as `source_id` on an order payment asks it to.'
                   ],
                   agent_payments_supported: [
                     :boolean,
                     comment: "Whether shoppers' AI agents can pay with the method, so `agent_payments_enabled` can be turned on."
                   ],
                   position: :number,
                   metadata: 'Record<string, unknown>',
                   preferences: 'Record<string, unknown>',
                   logo_url: [:string, nullable: true],
                   docs_url: [:string, nullable: true],
                   third_party: :boolean

          # Null capture_method means the method inherits from its store;
          # resolved_capture_method is what actually applies, so the dashboard
          # can show the inherited value.
          attributes :metadata, :active, :capture_method, :resolved_capture_method,
                     :storefront_visible, :position,
                     created_at: :iso8601, updated_at: :iso8601

          attribute :unattended_payments_supported, &:unattended_payments_supported?
          attribute :agent_payments_supported, &:agent_payments_supported?

          preference_attributes Spree::PaymentMethod, :agent_payments_enabled

          many :agent_payment_handlers, source: proc { offered_agent_payment_handlers },
                                        resource: proc { Spree.api.admin_agent_payment_handler_serializer }

          # Asking may call the provider, so only on request.
          many :agent_payment_requirements, source: proc { checked_agent_payment_requirements },
                                            resource: proc { Spree.api.admin_agent_payment_requirement_serializer },
                                            if: proc { expand?('agent_payment_requirements') }

          attribute :preferences, &:serialized_preferences
          attribute(:logo_url) { |payment_method| payment_method.class.logo_url }
          attribute(:docs_url) { |payment_method| payment_method.class.docs_url }
          attribute(:third_party) { |payment_method| payment_method.class.third_party? }

          # Written back as `rules`.
          many :payment_method_rules, key: :rules,
                                      resource: proc { Spree.api.admin_payment_method_rule_serializer },
                                      if: proc { expand?('rules') }

          expandable_custom_fields admin: true
        end
      end
    end
  end
end
