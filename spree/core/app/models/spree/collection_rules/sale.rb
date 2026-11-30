# frozen_string_literal: true

module Spree
  module CollectionRules
    # Products discounted below their compare-at price. `is_not_equal_to`
    # matches the products that are not.
    class Sale < Spree::CollectionRule
      include PricedInCurrency

      # What 6.0 also accepted for this rule, kept working under the names it has now.
      LEGACY_MATCH_POLICIES = { 'contains' => 'is_equal_to', 'does_not_contain' => 'is_not_equal_to' }.freeze

      before_validation { self.match_policy = LEGACY_MATCH_POLICIES.fetch(match_policy, match_policy) }

      def self.match_policies
        %w[is_equal_to is_not_equal_to]
      end

      def self.value_required?
        false
      end

      def apply(scope)
        match(scope, Spree::Product.on_sale(rule_currency))
      end
    end
  end
end
