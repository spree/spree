module Spree
  module Api
    module V3
      class PaymentSourceSerializer < BaseSerializer
        typelize gateway_payment_profile_id: [:string, nullable: true],
                 type: [:string, comment: 'What the customer paid with, as its payment provider names it: ' \
                                          'for example `klarna`, `paypal` or `ideal`. ' \
                                          '`payment_source` when the source has no kind of its own.'],
                 display_name: [:string, comment: 'The name of that kind for people, such as `Klarna` or `iDEAL`.']

        attributes :gateway_payment_profile_id

        attribute :type do |payment_source|
          Spree::PaymentSource.api_type_for(payment_source.try(:type))
        end

        attribute :display_name do |payment_source|
          kind = payment_source.class
          kind.respond_to?(:display_name) ? kind.display_name : kind.name.demodulize.titleize
        end

        expandable_custom_fields
      end
    end
  end
end
