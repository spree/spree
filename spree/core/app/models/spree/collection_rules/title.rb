module Spree
  module CollectionRules
    # Products whose name, in the store's default locale, matches the value.
    # Case-insensitive.
    class Title < Spree::CollectionRule
      reads :name

      def self.match_policies
        %w[is_equal_to is_not_equal_to contains does_not_contain starts_with ends_with]
      end

      def apply(scope)
        pattern = like_pattern
        # Built inside the block: the locale decides which translations it joins.
        matching = Mobility.with_locale(store.default_locale) do
          Spree::Product.where(store_id: store.id).i18n { name.matches(pattern, '\\') }.select(:id).to_sql
        end
        match(scope, Spree::Product.where("#{Spree::Product.quoted_table_name}.id IN (#{matching})"))
      end
    end
  end
end
