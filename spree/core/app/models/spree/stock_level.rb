module Spree
  class StockLevel < Spree.base_class
    has_prefix_id :sl

    acts_as_paranoid

    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::HasExternalReferences
    # Dual-emits the pre-rename `stock_item.*` names until 6.5.
    include Spree::StockLevel::CustomEvents

    publishes_lifecycle_events

    with_options inverse_of: :stock_levels do
      # `with_deleted` for the same reason as the variant: a deleted location's
      # levels are soft-deleted with it and still name it in the stock history.
      belongs_to :stock_location, -> { with_deleted }, class_name: 'Spree::StockLocation'
      belongs_to :variant, -> { with_deleted }, class_name: 'Spree::Variant'
    end
    has_many :stock_movements, inverse_of: :stock_level
    has_many :stock_reservations, class_name: 'Spree::StockReservation', inverse_of: :stock_level, dependent: :destroy
    has_many :active_stock_reservations, -> { active }, class_name: 'Spree::StockReservation', inverse_of: :stock_level

    validates :variant_id, uniqueness: { scope: :stock_location_id }, unless: :deleted_at

    validates :count_on_hand, numericality: {
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 2**31 - 1,
      only_integer: true
    }, if: :verify_count_on_hand?

    delegate :weight, :should_track_inventory?, :thumbnail, to: :variant
    delegate :name, :sku, to: :variant, prefix: true
    delegate :product, to: :variant

    after_save(if: :saved_changes?) { variant.touch }
    after_commit -> { variant&.product&.auto_match_collections(rule_types: [Spree::CollectionRules::InStock]) },
                 if: -> { destroyed? || sellability_changed? }
    after_touch { variant.touch }
    after_destroy { variant.touch }

    self.whitelisted_ransackable_attributes = %w[count_on_hand allocated_count reserved_count incoming_count
                                                 stock_location_id variant_id]
    search_by :variant_sku, :variant_product_name
    self.whitelisted_ransackable_scopes = %w[with_stock_status]
    self.ransackable_scope_types = { 'with_stock_status' => { list: 'text' } }
    self.whitelisted_ransackable_associations = %w[variant stock_location]

    scope :with_active_stock_location, -> { joins(:stock_location).merge(Spree::StockLocation.active) }

    # What a customer could still buy from this shelf, as an Arel expression:
    # the same subtraction {#purchasable_count} makes in Ruby. A list filters
    # on it, so it cannot be a Ruby method. Built through Arel rather than
    # interpolated into a string so the column names are quoted by the adapter
    # and nothing here can carry a fragment.
    #
    # @return [Arel::Nodes::Node]
    def self.purchasable_arel
      arel_table[:count_on_hand] - arel_table[:allocated_count] - arel_table[:reserved_count]
    end

    scope :in_stock, -> { where(purchasable_arel.gt(0)) }
    scope :out_of_stock, -> { where(purchasable_arel.lteq(0)) }

    # Running low but not yet out. Reads the store's `low_stock_threshold`
    # when none is passed, so the Inventory page's filter and the home
    # screen's counter ask the same question. A threshold of 0 turns the
    # warning off, which falls out of the bounds rather than needing a branch.
    scope :low_stock, ->(threshold = nil) {
      ceiling = threshold || Spree::Current.store&.preferred_low_stock_threshold || 0
      where(purchasable_arel.gt(0)).where(purchasable_arel.lteq(ceiling))
    }
    scope :with_incoming, -> { where(arel_table[:incoming_count].gt(0)) }
    scope :with_reserved, -> { where(arel_table[:reserved_count].gt(0)) }

    # The same two questions asked of a variant rather than one shelf: every
    # level of a variant whose stock, summed over all active locations, has run
    # out or is running low. A variant with plenty in one warehouse is not out
    # of stock because another location holds none of it. Untracked variants
    # have no count to run out of, so they never match; a backorderable one
    # still does, since selling on backorder is when restocking matters most.
    scope :out_of_stock_overall, -> { where(variant_id: variant_ids_by_total_purchasable { |total| total.lteq(0) }) }
    scope :low_stock_overall, lambda { |threshold = nil|
      ceiling = threshold || Spree::Current.store&.preferred_low_stock_threshold || 0
      where(variant_id: variant_ids_by_total_purchasable { |total| total.gt(0).and(total.lteq(ceiling)) })
    }

    # What the Inventory page's stock-status filter can ask for. Each names a
    # scope above; `STOCK_STATUS_SCOPES` is the allowlist that keeps a request
    # from naming any other method.
    STOCK_STATUS_SCOPES = %w[in_stock low_stock out_of_stock low_stock_overall out_of_stock_overall
                             with_incoming with_reserved].freeze

    # Ids of tracked variants whose purchasable units across
    # every active location satisfy the condition the block builds. Unscoped,
    # so the sum covers all locations even when the caller has narrowed the
    # list to one.
    #
    # @yieldparam total [Arel::Nodes::Node] the summed purchasable units
    # @return [ActiveRecord::Relation] a `variant_id` subquery
    def self.variant_ids_by_total_purchasable
      levels = unscoped.where(deleted_at: nil)
      levels.joins(:stock_location).merge(Spree::StockLocation.active).
        joins(:variant).where(spree_variants: { track_inventory: true, deleted_at: nil }).
        group(:variant_id).
        having(yield(Arel::Nodes::Sum.new([purchasable_arel]))).
        select(:variant_id)
    end

    # Rows in any of the named states — "out of stock, or with units on the
    # way" is one question a merchant asks, not two filters they combine.
    #
    # Splatted rather than taking one array: Ransack passes a multi-value
    # `q[with_stock_status][]` as one argument per value, so a single-parameter
    # lambda raises on the second. Unknown names are ignored rather than
    # refused — a stale bookmark should show a list, not an error — and the
    # allowlist is what keeps a request from naming any other method.
    scope :with_stock_status, ->(*statuses) {
      wanted = statuses.flatten.map(&:to_s) & STOCK_STATUS_SCOPES
      next all if wanted.empty?

      wanted.map { |status| public_send(status) }.reduce(:or)
    }

    # Stock levels for products assigned to `store`, walking
    # `variant → product → store`.
    #
    # Used by the admin API as the base scope so the controller can filter
    # directly by stock_location/variant without inheriting
    # `Spree::Store#stock_levels`'s extra joins or the variant default
    # ordering.
    scope :for_store, ->(store) {
      joins(variant: :product).where(spree_products: { store_id: store.id })
    }

    def backordered_inventory_units
      Spree::FulfillmentItem.backordered_for_stock_level(self)
    end

    # @api private
    # Physical stock changes through movements only — call a
    # {Spree::StockLocation} verb rather than this, so the change leaves an
    # audit row. Keeps the locked read-modify-write that
    # {#process_backorders} needs the delta for.
    #
    # @param force [Boolean] let the write leave the shelf below zero. Only a
    #   forced dispatch asks for this: the merchant has decided the parcel
    #   left whatever the ledger claims.
    def adjust_count_on_hand(value, force: false)
      with_lock do
        set_count_on_hand(count_on_hand + value, force: force)
      end
    end

    # @param force [Boolean] see {#adjust_count_on_hand}
    def set_count_on_hand(value, force: false)
      @forced_count_on_hand = force
      self.count_on_hand = value
      process_backorders(count_on_hand - count_on_hand_was)

      save!
    ensure
      # Scoped to this write: the exemption must not outlive the call that
      # asked for it.
      @forced_count_on_hand = false
    end

    # Units that are physically here and not already promised to a placed
    # order — what a customer can still buy from this level.
    def in_stock?
      available_count.positive?
    end

    # Tells whether it's available to be included in a shipment
    def available?
      in_stock? || backorderable?
    end

    # Promised units go up and down atomically: two fulfillments allocating
    # the same level concurrently must not read each other's value first, and
    # neither counter update needs the delta that count_on_hand's locked path
    # exists for.
    #
    # Touched afterwards because the counter write is a bare SQL update: it
    # runs no callbacks, so without this a placement taking the last unit would
    # leave the variant's cache keys and the search index claiming it is still
    # for sale, and would publish no stock_level.updated. Under the old model
    # the same change went through `save`, and this is what restores it.
    #
    # @param value [Integer] signed change
    # @return [void]
    def adjust_allocated_count(value)
      was_sellable = in_stock? || backorderable?
      value.negative? ? decrement!(:allocated_count, value.abs) : increment!(:allocated_count, value)
      touch
      variant&.product&.auto_match_collections(rule_types: [Spree::CollectionRules::InStock]) if was_sellable != (in_stock? || backorderable?)
    end

    # Withdraws up to +units+ of promise. Only a promise that exists can be
    # withdrawn — stock that leaves without ever having been allocated (a
    # stock transfer, or a fulfillment created before typed movements) must
    # not drive the counter below zero, which would make the level look more
    # available than it is.
    #
    # Locked, unlike its counterpart {#adjust_allocated_count}: the cap is read
    # from the same counter the write then moves, so two concurrent releases
    # reading before either writes would both pass a cap that only covered one
    # of them.
    #
    # @param units [Integer]
    # @return [void]
    def release_allocated_count(units)
      with_lock do
        withdrawn = [units.abs, allocated_count].min
        next if withdrawn.zero?

        adjust_allocated_count(-withdrawn)
      end
    end

    # Physical stock minus allocated units at this stock level. Distinct from
    # {Spree::Stock::Quantifier#available_stock}, which sums this across all
    # stock levels belonging to a variant.
    #
    # @return [Integer]
    def available_count
      count_on_hand - allocated_count
    end

    # Units a customer could still buy from this shelf: what is here, minus
    # what placed orders have taken, minus what checkouts in progress are
    # holding. The figure the Inventory page calls *Available*, and the Ruby
    # twin of {.purchasable_arel}, which the `in_stock` scopes filter on.
    #
    # @return [Integer]
    def purchasable_count
      available_count - reserved_count
    end

    # Units held by checkouts in progress. The counter follows the
    # reservation rows: each row adds itself on create, moves the figure on
    # a quantity change and gives it back on destroy, and
    # {Spree::StockReservation.withdraw} does the same for a batch delete.
    # Nothing else writes it; the `spree:stock:recount_levels` task repairs
    # drift, but another writer is the bug.
    #
    # @param value [Integer] signed change
    # @return [void]
    def adjust_reserved_count(value)
      adjust_clamped_counter(:reserved_count, value)
    end

    # Units on their way here on an open purchase order or an in-flight
    # transfer. Written only by the workflows that move those documents in
    # and out of that state and by the receipt recorder that lands the units.
    #
    # @param value [Integer] signed change
    # @return [void]
    def adjust_incoming_count(value)
      adjust_clamped_counter(:incoming_count, value)
    end

    def reduce_count_on_hand_to_zero
      set_count_on_hand(0) if count_on_hand > 0
    end

    private

    # Whether the level crossed between sellable and not, the only change an
    # in-stock collection rule can see.
    def sellability_changed?
      return true if saved_change_to_backorderable?
      return false unless saved_change_to_count_on_hand? || saved_change_to_allocated_count?

      on_hand_before = count_on_hand_before_last_save.to_i - allocated_count_before_last_save.to_i
      !backorderable? && on_hand_before.positive? != (count_on_hand.to_i - allocated_count.to_i).positive?
    end

    # One atomic UPDATE, clamped at zero in the statement itself so a
    # withdrawal larger than the counter — a level whose figure was already
    # repaired underneath a writer — stops at zero instead of eating into
    # what something else holds. No row lock is needed: the database
    # applies the arithmetic to the value it holds at that moment, and the
    # same statement stamps `updated_at`.
    #
    # The variant is touched for the reason {#adjust_allocated_count} gives:
    # a bare UPDATE runs no callbacks, and both figures change what the
    # variant's cache keys and search index say about it.
    def adjust_clamped_counter(column, value)
      return if value.zero?

      counter = self.class.arel_table[column]
      next_value =
        if value.positive?
          counter + value
        else
          Arel::Nodes::Case.new.when(counter.gt(value.abs)).then(counter - value.abs).else(0)
        end
      now = Time.current
      self.class.where(id: id).update_all(column => next_value, updated_at: now)
      self[column] = [self[column] + value, 0].max
      self.updated_at = now
      # Already written, so the instance stays clean for a later `with_lock`.
      clear_attribute_changes([column, :updated_at])
      variant.touch
    end

    # A shelf can only be driven below zero by a write that asked to, and then
    # it means Spree never saw those goods arrive — a receiving gap that heals
    # itself when the missing `received` movement lands. Every other writer, a
    # correction above all, is stopped: a hand-typed count below zero is a
    # typo, not a fact.
    def verify_count_on_hand?
      count_on_hand_changed? && count_on_hand.negative? &&
        count_on_hand < count_on_hand_was && !@forced_count_on_hand
    end

    # Process backorders based on amount of stock received
    # If stock was -20 and is now -15 (increase of 5 units), then we can process atmost 5 inventory orders.
    # If stock was -20 but then was -25 (decrease of 5 units), do nothing.
    def process_backorders(number)
      return unless number.positive?

      units = backordered_inventory_units.first(number) # We can process atmost n backorders
      filled_units = []

      units.each do |unit|
        break unless number.positive?

        # What this unit takes of the arriving stock — the whole unit, or the
        # part of it the arrival covers. Read before the split, because the
        # split leaves `unit.quantity` holding the *remainder*, and subtracting
        # that would let the next unit be filled from stock already spoken for.
        filled = [unit.quantity, number].min

        if unit.quantity > number
          # if required quantity is greater than available
          # split off and fulfill that
          split = unit.split_inventory!(number)
          filled_units << split if split.fill_backorder!
        else
          filled_units << unit if unit.fill_backorder!
        end
        number -= filled
      end

      # One recalculation per affected order, after the whole arrival is
      # allocated — filling five backorders on one order is one order update,
      # not five.
      filled_units.filter_map(&:order).uniq.each(&:fulfill!)
    end
  end
end
