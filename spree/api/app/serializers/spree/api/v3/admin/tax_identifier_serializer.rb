module Spree
  module Api
    module V3
      module Admin
        class TaxIdentifierSerializer < V3::TaxIdentifierSerializer
          typelize validation_status: [:string, nullable: true, enum: Spree::TaxIdentifier::VALIDATION_STATUSES, enum_type_name: 'TaxIdentifierValidationStatus'],
                   validated_at: [:string, nullable: true],
                   validation_evidence: ['Record<string, unknown>', nullable: true],
                   source: [:string, nullable: true, enum: Spree::TaxIdentifier::SOURCES, enum_type_name: 'TaxIdentifierSource'],
                   validatable: :boolean,
                   customer_changed_at: [:string, nullable: true, comment: "When a member last changed the company's number from the storefront. " \
                                                                           'Null once staff change it.'],
                   country_code: [:string, nullable: true, enum: Spree::IsoData.country_codes, enum_type_name: 'CountryCode'],
                   customer_id: [:string, nullable: true],
                   cart_id: [:string, nullable: true],
                   order_id: [:string, nullable: true]

          attributes :validation_status, :validation_evidence, :source,
                     validated_at: :iso8601, customer_changed_at: :iso8601, created_at: :iso8601, updated_at: :iso8601

          # Whether this installation can check a number of this kind at all —
          # what tells a nil verdict "not checked yet" apart from "nothing here
          # knows how to ask".
          attribute :validatable, &:validatable?

          attribute :country_code, &:country_code

          # The owner, reported under the name of what it is, so a client can
          # tell a customer's durable registration from a cart override or an
          # order's snapshot without reading a type string.
          attribute :customer_id do |tax_identifier|
            tax_identifier.owner&.prefixed_id if tax_identifier.owner.is_a?(Spree.customer_class)
          end

          attribute :cart_id do |tax_identifier|
            tax_identifier.owner&.prefixed_id if tax_identifier.owner.is_a?(Spree::Cart)
          end

          attribute :order_id do |tax_identifier|
            tax_identifier.owner&.prefixed_id if tax_identifier.owner.is_a?(Spree::Order)
          end
        end
      end
    end
  end
end
