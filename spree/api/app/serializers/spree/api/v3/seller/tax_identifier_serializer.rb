module Spree
  module Api
    module V3
      module Seller
        class TaxIdentifierSerializer < V3::BaseSerializer
          typelize kind: [:string, comment: 'Tax identifier kind, keyed to a registered validator. Built-in: eu_vat. Extensions may register more.'], value: :string,
                   validation_status: [:string, nullable: true, enum: Spree::TaxIdentifier::VALIDATION_STATUSES, enum_type_name: 'TaxIdentifierValidationStatus'],
                   validated_at: [:string, nullable: true],
                   validatable: :boolean

          attributes :kind, :value, :validation_status, validated_at: :iso8601

          # Whether this installation can check a number of this kind at all —
          # what tells a nil verdict "not checked yet" apart from "nothing here
          # knows how to ask".
          attribute :validatable, &:validatable?
        end
      end
    end
  end
end
