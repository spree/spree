module Spree
  class Promotion
    module Rules
      # Promotion rule matching an order against product tags, the same shape
      # as the Collection rule, its `none` policy included. Item-level actions
      # discount only the tagged products (or, under `none`, everything but
      # them). Tags match whatever their letter case, as they do elsewhere.
      class Tag < Spree::PromotionRule
        MATCH_POLICIES = %w[any all none].freeze

        PARSE_TAGS = ->(values) { Array(values).flat_map { |value| value.to_s.split(',') }.map(&:strip).compact_blank.uniq(&:downcase) }
        private_constant :PARSE_TAGS

        preference :tags, :array, of: :string, default: [], parse_on_set: PARSE_TAGS
        preference :match_policy, :string, default: MATCH_POLICIES.first, choices: MATCH_POLICIES

        def self.api_type
          'tag'
        end

        def eligible?(order, _options = {})
          # A rule instance is reused across checks, so start each one clean.
          eligibility_errors.clear

          # No tags picked yet matches no order, so an order-level action
          # cannot discount everything.
          if preferred_tags.empty?
            eligibility_errors.add(:base, eligibility_error_message(:no_matching_tags))
            return false
          end

          if exclusion?
            if order.line_items.any? && order.line_items.all? { |line_item| tagged?(line_item) }
              eligibility_errors.add(:base, eligibility_error_message(:only_excluded_products))
            end
            return eligibility_errors.empty?
          end

          order_products = Spree::Product.where(id: order.product_ids)

          if preferred_match_policy == 'all'
            unless preferred_tags.all? { |tag| order_products.tagged_with([tag], on: :tags).exists? }
              eligibility_errors.add(:base, eligibility_error_message(:missing_tag))
            end
          elsif !order_products.tagged_with(preferred_tags, any: true, on: :tags).exists?
            eligibility_errors.add(:base, eligibility_error_message(:no_matching_tags))
          end

          eligibility_errors.empty?
        end

        def actionable?(line_item)
          exclusion? ? !tagged?(line_item) : tagged?(line_item)
        end

        def excludes?(line_item)
          exclusion? && tagged?(line_item)
        end

        private

        def tagged?(line_item)
          return false if preferred_tags.empty?

          @tagged ||= {}
          @tagged.fetch([line_item.product_id, preferred_tags]) do
            @tagged[[line_item.product_id, preferred_tags]] =
              Spree::Product.where(id: line_item.product_id).tagged_with(preferred_tags, any: true, on: :tags).exists?
          end
        end
      end
    end
  end
end
