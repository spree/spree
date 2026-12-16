module Spree
  module Api
    module V3
      class CustomFieldChoiceSerializer < BaseSerializer
        _attributes.delete(:id)

        typelize value: :string, label: :string

        attributes :value, :label
      end
    end
  end
end
