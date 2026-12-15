# frozen_string_literal: true

module Spree
  module CollectionRules
    class Tag < Spree::CollectionRule
      reads :tags

      # Matches the `tags` context only, never a product's labels. The gem's
      # exclusion query ignores `on:`, so exclusions subtract the matches.
      def apply(scope)
        case match_policy
        when 'is_equal_to'
          scope.tagged_with(value, on: :tags)
        when 'contains'
          scope.tagged_with(value, on: :tags, any: true)
        when 'is_not_equal_to', 'does_not_contain'
          scope.where.not(id: Spree::Product.tagged_with(value, on: :tags, any: true).reselect(:id))
        else
          scope
        end
      end
    end
  end
end
