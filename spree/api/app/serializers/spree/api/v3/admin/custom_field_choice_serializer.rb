module Spree
  module Api
    module V3
      module Admin
        class CustomFieldChoiceSerializer < V3::CustomFieldChoiceSerializer
          # The default-language label, the one the definition's update writes.
          attribute :label do |choice|
            choice.in_source_language(&:label)
          end
        end
      end
    end
  end
end
