# frozen_string_literal: true

module Spree
  class ProductCollection < Spree.base_class
    self.table_name = 'spree_product_collections'

    has_prefix_id :pcoll

    publishes_lifecycle_events only: %i[create delete]

    acts_as_list scope: :collection

    # products_count is a plain Rails counter_cache on the collection (collections are
    # flat, so — unlike Classification — there is no descendant-inclusive recompute).
    belongs_to :product, -> { with_deleted }, class_name: 'Spree::Product', counter_cache: :collections_count, touch: true,
                                              inverse_of: :product_collections
    belongs_to :collection, class_name: 'Spree::Collection', counter_cache: :products_count, touch: true,
                            inverse_of: :product_collections

    delegate :store, to: :product, allow_nil: true

    SOURCES = %w[manual rule].freeze

    # Nullable in the database until 6.4 (docs/plans/6.1-collections-merchandising.md):
    # every new row names it, and rows from before 6.1 still save until the
    # upgrade step fills theirs.
    validates :source, inclusion: { in: SOURCES }, on: :create
    validates :source, inclusion: { in: SOURCES }, allow_nil: true, on: :update

    validates :position, numericality: { only_integer: true, allow_blank: true, allow_nil: true }
    validates :collection_id, uniqueness: { scope: :product_id, message: :already_linked, allow_blank: true }

    # @return [Boolean] whether a merchant picked the product. A row from
    # before 6.1 has no source yet; on a manual collection it was picked.
    def hand_picked?
      source == 'manual' || (source.nil? && collection.manual?)
    end

    # How each product joined the collection, in one query: `manual` for a
    # hand-pick, `rule` for a rule match. Follows {#hand_picked?} for rows
    # from before 6.1.
    #
    # @param collection [Spree::Collection]
    # @param product_ids [Array<Integer>]
    # @return [Hash{Integer => String}] product id => `manual` or `rule`
    def self.sources_for(collection, product_ids)
      where(collection_id: collection.id, product_id: product_ids).pluck(:product_id, :source).to_h do |product_id, source|
        [product_id, source || (collection.manual? ? 'manual' : 'rule')]
      end
    end

    # Makes existing rule memberships hand-picked, keeping their positions.
    #
    # @param collection_ids [Array<Integer>, ActiveRecord::Relation]
    # @param product_ids [Array<Integer>, ActiveRecord::Relation]
    # @return [Integer] the rows changed
    def self.hand_pick(collection_ids:, product_ids:)
      where(collection_id: collection_ids, product_id: product_ids, source: [nil, 'rule']).
        update_all(source: 'manual', updated_at: Time.current)
    end

    # Renumbers the collections' memberships from 1 in their current order,
    # in one statement that writes only the rows whose position changes.
    #
    # @param collection_ids [Array<Integer>, Integer]
    # @return [void]
    def self.repack_positions(collection_ids)
      table = quoted_table_name
      row_number = "ROW_NUMBER() OVER (PARTITION BY #{table}.collection_id ORDER BY #{table}.position, #{table}.id)"
      ranked = where(collection_id: collection_ids).select(:id, Arel.sql("#{row_number} AS packed_position")).to_sql
      moved = "#{table}.position IS NULL OR #{table}.position <> ranked.packed_position"

      # MySQL joins the ranking into the update; PostgreSQL and SQLite read it from a FROM clause.
      connection.exec_update(
        if Spree.mysql?
          "UPDATE #{table} INNER JOIN (#{ranked}) ranked ON ranked.id = #{table}.id SET #{table}.position = ranked.packed_position WHERE #{moved}"
        else
          "UPDATE #{table} SET position = ranked.packed_position FROM (#{ranked}) ranked WHERE ranked.id = #{table}.id AND (#{moved})"
        end
      )
    end

    self.whitelisted_ransackable_attributes = %w[collection_id product_id source]
  end
end
