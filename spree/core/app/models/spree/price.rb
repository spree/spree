module Spree
  class Price < Spree.base_class
    # Which engine produced this answer — nil for Spree's own catalog, a
    # provider's registry key otherwise. Transient: set by
    # Spree::Pricing::PriceResolution on the way out and copied onto the line
    # item as price_source. Not a column, because a catalog row is the same
    # row whoever asked for it.
    attr_accessor :price_source

    has_prefix_id :price

    include Spree::StorePreferences
    include Spree::CanonicalDecimals

    canonical_decimals :amount, :compare_at_amount, places: Spree::Money::Rounding::UNIT_PRICE_DECIMALS

    publishes_lifecycle_events

    acts_as_paranoid

    # The largest amount decimal(19,4) holds.
    MAXIMUM_AMOUNT = BigDecimal('999_999_999_999_999.9999')

    # How many breaks one variant may carry on one list in one currency. A UI
    # sanity bound rather than a technical one — but enforced here so no
    # writer can get past it, since the resolver scans a variant's rows for
    # every priced line (docs/plans/6.0-volume-pricing.md).
    MAXIMUM_BREAKS_PER_VARIANT = 10

    # The fields a removal event names the row by.
    REMOVAL_FIELDS = %w[price_list_id variant_id currency min_quantity amount].freeze
    # How often a destroy follows a row that concurrent updates keep moving
    # between lists before it settles for the last list it read.
    MAX_LIST_LOCK_ATTEMPTS = 3
    private_constant :REMOVAL_FIELDS, :MAX_LIST_LOCK_ATTEMPTS

    belongs_to :variant, -> { with_deleted }, class_name: 'Spree::Variant', inverse_of: :prices
    belongs_to :price_list, class_name: 'Spree::PriceList', optional: true

    has_many :price_histories, class_name: 'Spree::PriceHistory', dependent: :delete_all

    before_validation :ensure_currency
    before_save :remove_compare_at_amount_if_equals_amount
    # A row destroyed on its own (through the API) is announced here when it
    # was on a price list; a deleted variant or product announces its rows'
    # memberships once, after they are all gone. Bulk writers skip callbacks
    # and announce their own. Prepended so the locks are the destroy's first
    # reads: on MySQL an earlier read would fix a snapshot that hides a
    # concurrent write.
    before_destroy :lock_price_list, prepend: true, unless: :destroyed_by_association
    after_save :record_price_history, if: :should_record_price_history?
    after_save :touch_variant, if: -> { saved_changes? && (amount.present? || amount_before_last_save.present?) }
    after_destroy :touch_variant, if: -> { amount.present? }
    after_destroy :announce_price_list_removal, if: :removed_from_price_list?

    # legacy behavior
    validates :amount, allow_nil: true, numericality: {
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: MAXIMUM_AMOUNT
    }, if: -> { Spree::Config.allow_empty_price_amount }

    # new behavior - prices on a price_list can have nil amounts (placeholder prices)
    validates :amount, allow_nil: false, numericality: {
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: MAXIMUM_AMOUNT
    }, unless: -> { Spree::Config.allow_empty_price_amount || price_list_id.present? }

    validates :compare_at_amount, allow_nil: true, numericality: {
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: MAXIMUM_AMOUNT
    }

    validates :currency, presence: true

    validates :min_quantity, presence: true,
              numericality: { only_integer: true, greater_than: 0 }
    validate :break_requires_price_list
    validate :breaks_within_cap
    validate :ladder_does_not_rise

    scope :with_currency, ->(currency) { where(currency: currency) }
    scope :non_zero, -> { where.not(amount: [nil, 0]) }
    scope :discounted, -> { where('compare_at_amount > amount') }
    scope :base_prices, -> { where(price_list_id: nil) }
    # Base prices with an amount: what puts a product on sale to everyone in a
    # currency (docs/plans/6.0-volume-pricing.md).
    scope :listing, -> { base_prices.where.not(amount: nil) }
    # A variant's rungs above its ordinary price on a list.
    scope :breaks, -> { where.not(min_quantity: 1) }
    scope :for_price_list, ->(price_list) { where(price_list_id: price_list) }
    scope :for_products, lambda { |products, currency = nil|
      currency ||= Spree::Store.default.default_currency

      with_currency(currency).joins(:variant).where(
        Spree::Variant.table_name => { product_id: products }
      )
    }

    extend DisplayMoney
    money_methods :amount, :price, :compare_at_amount
    alias display_compare_at_price display_compare_at_amount

    self.whitelisted_ransackable_attributes = %w[amount compare_at_amount currency min_quantity price_list_id variant_id]
    self.whitelisted_ransackable_associations = %w[variant price_list]
    self.whitelisted_ransackable_scopes = %i[search]
    self.ransackable_scope_types = { 'search' => 'text' }

    # Free-text search delegated to `Spree::Variant.search` (SKU + product
    # name + option-value presentation), wrapped in a subquery so that
    # multi-option-value variants don't produce duplicate Price rows —
    # the prices index has `collection_distinct?` off (PG DISTINCT +
    # ORDER BY incompat), so any join-based predicate would double up.
    scope :search, ->(query) {
      next all if query.blank?

      where(variant_id: Spree::Variant.search(query).select(:id))
    }

    attribute :eligible_for_collection_matching, :boolean, default: false
    before_validation -> { self.eligible_for_collection_matching = new_record? ? discounted? : discounted? != was_discounted? }
    after_commit :auto_match_product_collections

    def money
      Spree::Money.new(amount || 0, currency: currency.upcase)
    end

    # Returns the amount in cents
    # @return [Integer]
    def amount_in_cents
      display_amount&.amount_in_cents
    end

    def compare_at_money
      Spree::Money.new(compare_at_amount || 0, currency: currency)
    end

    # Returns the compare at amount for display
    # @return [Spree::Money, nil]
    def display_compare_at_amount
      return nil if compare_at_amount.nil?

      Spree::Money.new(compare_at_amount, currency: currency)
    end

    # Returns the compare at amount in cents
    # @return [Integer, nil]
    def compare_at_amount_in_cents
      return nil if compare_at_amount.nil?

      display_compare_at_amount.amount_in_cents
    end

    alias_attribute :price, :amount
    alias_attribute :compare_at_price, :compare_at_amount

    # @deprecated Prices are charged as entered for every buyer since 6.0. Use {#price}; removed in 6.3.
    def price_including_vat_for(_price_options = {})
      Spree::Deprecation.warn(
        'Spree::Price#price_including_vat_for is deprecated and will be removed in Spree 6.3. Prices are charged as entered; use #price instead.'
      )
      price
    end

    # @deprecated Use {#compare_at_price}; removed in 6.3.
    def compare_at_price_including_vat_for(_price_options = {})
      Spree::Deprecation.warn(
        'Spree::Price#compare_at_price_including_vat_for is deprecated and will be removed in Spree 6.3. ' \
        'Prices are charged as entered; use #compare_at_price instead.'
      )
      compare_at_price
    end

    # @deprecated Use {#display_price}; removed in 6.3.
    def display_price_including_vat_for(_price_options = {})
      Spree::Deprecation.warn(
        'Spree::Price#display_price_including_vat_for is deprecated and will be removed in Spree 6.3. ' \
        'Prices are charged as entered; use #display_price instead.'
      )
      display_price
    end

    # @deprecated Use {#display_compare_at_price}; removed in 6.3.
    def display_compare_at_price_including_vat_for(_price_options = {})
      Spree::Deprecation.warn(
        'Spree::Price#display_compare_at_price_including_vat_for is deprecated and will be removed in Spree 6.3. ' \
        'Prices are charged as entered; use #display_compare_at_price instead.'
      )
      display_compare_at_price
    end

    # returns the name of the price in a format of variant name and currency
    #
    # @return [String]
    def name
      "#{variant.name} - #{currency.upcase}"
    end

    # returns true if the price is discounted
    #
    # @return [Boolean]
    def discounted?
      compare_at_amount.to_i.positive? && amount.present? && compare_at_amount > amount
    end

    # returns true if the price was discounted
    #
    # @return [Boolean]
    def was_discounted?
      compare_at_amount_was.to_i.positive? && compare_at_amount_was > amount_was
    end

    # returns true if the price is zero
    #
    # @return [Boolean]
    def zero?
      amount.nil? || amount.zero?
    end

    # returns true if the price is not zero
    #
    # @return [Boolean]
    def non_zero?
      !zero?
    end

    # Returns the price history record with the lowest amount in the last 30 days
    # Used for EU Omnibus Directive compliance
    #
    # @return [Spree::PriceHistory, nil]
    def prior_price
      price_histories.where(recorded_at: 30.days.ago..).order(:amount).first
    end

    # Prices carry no store of their own; the variant's product owns it.
    # @return [Spree::Store, nil]
    def preference_store
      variant&.product&.store
    end

    # The first rung of `[[quantity, amount], ...]` costing more than the
    # quantity below it buys — the rung beneath, or `floor` for a ladder
    # starting above one unit. Returned as `[quantity, amount, floor]`.
    #
    # @param ladder [Array<Array>] rungs by quantity
    # @param floor [BigDecimal, nil]
    # @return [Array, nil]
    def self.rising_rung(ladder, floor)
      bottom_quantity, bottom_amount = ladder.first
      return if bottom_quantity.nil?

      # The bottom rung answers to the floor, and is checked first so the rung
      # named is the first breach reading upward — a merchant who fixes what
      # they are told to fix should not meet a second error beneath it.
      if bottom_quantity != 1 && floor.present? && bottom_amount > floor
        return [bottom_quantity, bottom_amount, floor]
      end

      ladder.each_cons(2) do |(_, below), (quantity, amount)|
        return [quantity, amount, below] if amount > below
      end

      nil
    end

    # Whether this row is a quantity break rather than the list's ordinary
    # price for the variant.
    # @return [Boolean]
    def quantity_break?
      min_quantity.to_i > 1
    end

    private

    def removed_from_price_list?
      destroyed_by_association ? price_list_id.present? : @removed_row&.fetch('price_list_id').present?
    end

    # Locks the lists the row is on, then the row, the list-then-row order the
    # price writers use, and names the removal by the row as that locked read
    # returns it: a concurrent request may have removed it, changed it, or
    # moved it on or off a list while this one waited. Plain reads find the
    # lists to lock first; a row moved again before the row lock is announced
    # on its new list without waiting for that list's lock.
    def lock_price_list
      @locked_list_ids = []
      list_id = price_list_id || self.class.where(id: id).pick(:price_list_id)

      MAX_LIST_LOCK_ATTEMPTS.times do
        break if list_id.nil? || @locked_list_ids.include?(list_id)

        @locked_list_ids.concat(Spree::PriceList.lock_for_membership_change([list_id]))
        list_id = self.class.where(id: id).pick(:price_list_id)
      end

      live = self.class.where(id: id).lock.pick(*REMOVAL_FIELDS)
      @removed_row = live && REMOVAL_FIELDS.zip(live).to_h
      @removed_elsewhere = live.nil?
    end

    def announce_price_list_removal
      return if @removed_elsewhere

      # The variant or product announces the membership, for every list a row
      # went from, including one priced after it took its locks.
      variant&.removed_price_list_ids&.add(price_list_id) if destroyed_by_association

      row = destroyed_by_association ? attributes.slice(*REMOVAL_FIELDS) : @removed_row
      price_list = Spree::PriceList.find_by(id: row['price_list_id'])
      product_id = if row['variant_id'] == variant_id
                     variant&.product_id
                   else
                     Spree::Variant.with_deleted.where(id: row['variant_id']).pick(:product_id)
                   end
      return if price_list.nil? || product_id.nil?

      if row['amount'].present?
        price_list.publish_price_events([{ variant_id: row['variant_id'].to_s, product_id: product_id,
                                           currency: row['currency'], min_quantity: row['min_quantity'],
                                           amount: nil, previous_amount: row['amount'] }])
      end
      return if destroyed_by_association

      price_list.touch_in_lock_order(@locked_list_ids)
      price_list.register_departed_products([product_id])
    end

    # A sale flip counts on any row; an amount or currency only on a base
    # price, which is what price rules read. A row moved onto or off a price
    # list was or became a base price.
    def auto_match_product_collections
      base_price_changed = saved_change_to_price_list_id? ||
                           (price_list_id.nil? && (destroyed? || saved_change_to_amount? || saved_change_to_currency?))
      return unless eligible_for_collection_matching? || base_price_changed

      variant&.product&.auto_match_collections(changed: [:prices])
    end

    # Base prices are what a shopper is quoted on a product page, and a
    # quantity-dependent shop price would make every PDP quantity-dependent —
    # a storefront surface v1 deliberately does not open
    # (docs/plans/6.0-volume-pricing.md). Lifting this later is deleting this
    # method; the column is already the right one.
    def break_requires_price_list
      return unless quantity_break?
      return if price_list_id.present?

      errors.add(:min_quantity, :requires_price_list)
    end

    # Counted the way the constant is named: breaks *above* the bottom rung,
    # so a variant priced at one figure plus ten breaks is exactly at the
    # limit. Placeholder rows carry no amount and charge nothing, so they do
    # not fill the ladder — the bulk path counts the same rows, and a cap two
    # writers disagree about is one that refuses what it just allowed.
    def breaks_within_cap
      return unless quantity_break?
      return if price_list_id.blank? || variant_id.blank? || currency.blank?
      return unless will_save_change_to_attribute?(:min_quantity) || new_record?

      siblings = self.class.where(variant_id: variant_id, currency: currency, price_list_id: price_list_id).
                 breaks.where.not(amount: nil)
      siblings = siblings.where.not(id: id) if persisted?
      return if siblings.count < MAXIMUM_BREAKS_PER_VARIANT

      errors.add(:min_quantity, :too_many_breaks, count: MAXIMUM_BREAKS_PER_VARIANT)
    end

    # A break promises a better price for a bigger order, so no rung may cost
    # more than the quantity below it buys. Judged over the ladder this save
    # would leave behind rather than this row alone: lowering one rung strands
    # every rung above it, and a base price is the floor each ladder falls
    # through to. The bulk path judges the same way; this covers the
    # single-row writers, as the break cap is covered on both
    # (docs/plans/6.0-volume-pricing.md).
    def ladder_does_not_rise
      return if amount.nil? || variant_id.blank? || currency.blank?
      return unless new_record? || will_save_change_to_attribute?(:amount) || will_save_change_to_attribute?(:min_quantity)

      breach = affected_ladders.lazy.filter_map { |list_id, floor| self.class.rising_rung(resulting_ladder(list_id), floor) }.first
      return if breach.nil?

      errors.add(:amount, :leaves_a_rising_ladder,
                 quantity: breach[0],
                 amount: Spree::Money.new(breach[1], currency: currency),
                 floor: Spree::Money.new(breach[2], currency: currency))
    end

    # The ladders this row can disturb, each with the floor it falls through
    # to: its own list for a break, and every ladder the variant carries for a
    # base price, since that is the floor they all read.
    #
    # @return [Array<Array>] `[[price_list_id, floor], ...]`
    def affected_ladders
      if price_list_id.present?
        base = self.class.base_prices.where(variant_id: variant_id, currency: currency).
               where.not(amount: nil).pick(:amount)
        return [[price_list_id, base]]
      end

      self.class.where(variant_id: variant_id, currency: currency).
        where.not(price_list_id: nil).where.not(amount: nil).
        distinct.pluck(:price_list_id).map { |list_id| [list_id, amount] }
    end

    # One list's rungs as this save would leave them, by quantity.
    #
    # @return [Array<Array>] `[[quantity, amount], ...]`
    def resulting_ladder(list_id)
      rows = self.class.where(variant_id: variant_id, currency: currency, price_list_id: list_id).where.not(amount: nil)
      rows = rows.where.not(id: id) if persisted?
      rungs = rows.pluck(:min_quantity, :amount).to_h
      rungs[min_quantity] = amount if price_list_id == list_id
      rungs.sort_by(&:first)
    end

    # Stands in for `touch: true` on the variant, skipping placeholder rows: a
    # price list holds one without an amount for every variant and currency
    # nobody has priced yet, and it charges nothing, so writing one changes no
    # price a shopper sees — yet the touch would expire the product's cached
    # responses and reindex it for search.
    def touch_variant
      variant&.touch_later
    end

    def should_record_price_history?
      price_list_id.nil? &&
        amount.present? &&
        saved_change_to_amount? &&
        store_preference(:track_price_history)
    end

    def record_price_history
      Spree::PriceHistory.create!(
        price: self,
        variant_id: variant_id,
        amount: amount,
        compare_at_amount: compare_at_amount,
        currency: currency,
        recorded_at: Time.current
      )
    end

    def ensure_currency
      self.currency ||= Spree::Store.default.default_currency
    end

    # removes the compare at amount if it is the same as the amount
    def remove_compare_at_amount_if_equals_amount
      self.compare_at_amount = nil if compare_at_amount == amount
    end
  end
end
