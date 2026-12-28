require 'spree/api/preference_families'
require 'spree/api/sdk_schema_file'

module Spree
  module Api
    # Exports each configurable family's preference schemas
    # ({Spree::Api::PreferenceFamilies}), from which the Admin and Seller SDKs'
    # preference types are written.
    class PreferenceTypes
      include SdkSchemaFile

      PATH = 'packages/sdk-core/schemas/preferences.json'.freeze

      # Families nested in their owner instead of serialized as rows of their own.
      NESTED = %w[DeliveryCalculator PromotionCalculator].freeze

      # @return [Array<Hash>] every family, with the JSON Schema of each type's preferences
      def data
        PreferenceFamilies.schemas.map do |family, members|
          {
            name: family,
            nested: NESTED.include?(family),
            seller: PreferenceFamilies::SELLER.include?(family),
            types: members.map do |type, schema|
              { type: type, name: PreferenceFamilies.member_name(family, type), schema: schema }
            end
          }
        end
      end
    end
  end
end
