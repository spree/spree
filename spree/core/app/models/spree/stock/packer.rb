module Spree
  module Stock
    class Packer
      attr_reader :stock_location, :inventory_units, :splitters, :owner

      # @param owner [Spree::Cart, Spree::Order, nil] the purchase being
      #   packed. Every package it builds carries this, including the ones
      #   splitters derive, because a proposed package's inventory units
      #   belong to no order yet — so anything reading the buyer through the
      #   package (the packaging tare, the channel and company eligibility
      #   rules) would otherwise see nothing.
      # Every candidate location's levels for the given variants in one query,
      # lowest id first as StockLocation#stock_level reads, for packing several
      # locations without a read per location.
      #
      # @param stock_locations [Array<Spree::StockLocation>]
      # @param variant_ids [Array]
      # @return [Hash{Integer => Hash{Integer => Spree::StockLevel}}] by location, then variant
      def self.stock_levels_by_location(stock_locations, variant_ids)
        Spree::StockLevel.where(stock_location_id: stock_locations.map(&:id), variant_id: variant_ids).
          order(:id).group_by(&:stock_location_id).
          transform_values { |levels| levels.group_by(&:variant_id).transform_values(&:first) }
      end

      # @param stock_levels [Hash{Integer => Spree::StockLevel}, nil] this
      #   location's levels by variant id, when the caller read them already
      # @param held [Hash{Integer => Integer}] units other checkouts hold, by
      #   stock level id; never packed on hand, so they are backordered where
      #   the level allows it and left for another location otherwise
      # @param unmet [Hash{Spree::InventoryUnit => Integer}, nil] what each unit
      #   still lacks after the locations packed before this one, shared across
      #   them; units still short are filled first here
      def initialize(stock_location, inventory_units, splitters = [Splitter::Base], owner: nil, stock_levels: nil, held: {},
                     unmet: nil)
        @stock_location = stock_location
        @inventory_units = inventory_units
        @stock_levels = stock_levels
        @held = held
        @unmet = unmet
        @splitters = splitters
        @owner = owner
      end

      def packages
        if splitters.empty?
          [default_package]
        else
          build_splitter.split [default_package]
        end
      end

      def default_package
        package = build_package

        # Group by variant_id as grouping by variant fires cached query.
        units_by_variant_id = inventory_units.group_by(&:variant_id)
        # The package's variants and their levels here, each in one query
        # rather than one per variant. Lowest id first, as StockLocation#stock_level reads.
        variants = variants_for(units_by_variant_id)
        stock_levels = @stock_levels || stock_location.stock_levels.where(variant_id: units_by_variant_id.keys).order(:id).
                       group_by(&:variant_id).transform_values(&:first)

        units_by_variant_id.each do |variant_id, units|
          variant = variants[variant_id] || Spree::Variant.find(variant_id)
          if variant.should_track_inventory?
            stock_level = stock_levels[variant_id]
            next if stock_level.nil?

            on_hand, backordered = stock_location.fill_status(variant, units.sum(&:quantity),
                                                              stock_level: stock_level, held: @held.fetch(stock_level.id, 0))
            # Two lines of one variant draw on one shelf, so it is split
            # between them in order rather than offered to each in full.
            on_hand_by_unit = split_on_hand(units, on_hand)
            units.each do |original|
              # Can be used by others, do not use directly
              unit = original.dup
              unit_on_hand = on_hand_by_unit[original]
              unit_backordered = [backordered, unit.quantity - unit_on_hand].min
              backordered -= unit_backordered

              package.add(FulfillmentItem.split(unit, unit_backordered), :backordered) if unit_backordered.positive?
              package.add(FulfillmentItem.split(unit, unit_on_hand), :on_hand) if unit_on_hand.positive?
            end
          else
            units.each { |unit| package.add unit.dup }
          end
        end

        package
      end

      # The single point every package this packer emits is born at, so the
      # owner cannot be lost by a splitter that builds its own.
      #
      # @return [Spree::Stock::Package]
      def build_package(contents = [])
        package = Package.new(stock_location, contents)
        package.owner = owner
        package
      end

      private

      # What each unit still lacks after the locations packed before this one
      # is served first, so a shelf too short for every line covers them all
      # before one gets more. What is left is offered up to each unit's full
      # quantity, the alternative the Prioritizer falls back to when an
      # earlier location cannot deliver.
      def split_on_hand(units, on_hand)
        shares = Hash.new(0).compare_by_identity
        if @unmet
          units.each do |unit|
            share = [on_hand, @unmet[unit].clamp(0, unit.quantity)].min
            shares[unit] += share
            on_hand -= share
            @unmet[unit] -= share
          end
        end
        units.each do |unit|
          share = [on_hand, unit.quantity - shares[unit]].min
          shares[unit] += share
          on_hand -= share
        end
        shares
      end

      # The units' own variants when they carry them, so a cart's variants are
      # read once however many locations are packed.
      def variants_for(units_by_variant_id)
        variants = units_by_variant_id.each_with_object({}) do |(variant_id, units), loaded|
          loaded[variant_id] = units.first.variant if units.first.association(:variant).loaded?
        end
        missing_ids = units_by_variant_id.keys - variants.keys
        missing_ids.empty? ? variants : variants.merge(Spree::Variant.where(id: missing_ids).index_by(&:id))
      end

      def build_splitter
        splitter = nil
        splitters.reverse_each do |klass|
          splitter = klass.new(self, splitter)
        end
        splitter
      end
    end
  end
end
