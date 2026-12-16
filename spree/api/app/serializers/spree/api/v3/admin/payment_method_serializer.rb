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
                   supports_saved_card_linking: [
                     :boolean,
                     comment: 'Whether the method can link customers to the cards saved at its provider account, with `link_saved_cards`.'
                   ],
                   supports_saved_card_verification: [
                     :boolean,
                     comment: 'Whether the method can confirm saved cards with its provider, which a `saved_cards` import needs.'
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
          attribute :supports_saved_card_linking, &:supports_saved_card_linking?
          attribute :supports_saved_card_verification, &:supports_saved_card_verification?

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
