module Spree
  module OrderRouting
    module Rules
      # Prefers locations that can fulfill more demand on their own.
      # Higher coverage → lower (better) rank, so the location that single-handedly
      # covers the most variants wins. Coverage is counted per distinct variant
      # so a variant repeated across multiple line items isn't double-counted.
      class MinimizeSplits < Spree::OrderRoutingRule
        def rank(order, locations)
          demand = required_quantity_by_variant(order)
          counts = stock_level_counts(demand.keys, locations)

          locations.map do |loc|
            coverage = demand.count do |variant_id, qty|
              (counts[[loc.id, variant_id]] || 0) >= qty
            end

            LocationRanking.new(location: loc, rank: -coverage)
          end
        end

        # Stock is read once for all the candidates, on a copy of the rule that
        # lasts for a single ranking.
        def for_candidates(locations)
          clone.tap { |rule| rule.candidate_locations = locations }
        end

        protected

        def candidate_locations=(locations)
          @candidate_locations = locations
          @candidate_counts = {}
        end

        private

        def required_quantity_by_variant(order)
          order.line_items.each_with_object(Hash.new(0)) do |li, h|
            next if li.variant_id.nil?

            h[li.variant_id] += li.quantity
          end
        end

        # One query for the entire location × variant matrix instead of
        # N variants × M locations stock_level lookups.
        def stock_level_counts(variant_ids, locations)
          return {} if variant_ids.empty? || locations.empty?
          return load_stock_level_counts(variant_ids, locations) if @candidate_locations.nil? || (locations - @candidate_locations).any?

          @candidate_counts[variant_ids] ||= load_stock_level_counts(variant_ids, @candidate_locations)
        end

        def load_stock_level_counts(variant_ids, locations)
          Spree::StockLevel
            .where(stock_location_id: locations.map(&:id), variant_id: variant_ids)
            .pluck(:stock_location_id, :variant_id, :count_on_hand, :allocated_count)
            .each_with_object({}) { |(loc_id, var_id, on_hand, allocated), h| h[[loc_id, var_id]] = on_hand - allocated }
        end
      end
    end
  end
end
