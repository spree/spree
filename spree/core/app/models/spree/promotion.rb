module Spree
  class Promotion < Spree.base_class
    has_prefix_id :promo  # Spree-specific: promotion

    include Spree::SingleStoreResource
    include Spree::HasCustomFields
    include Spree::Metadata
    if defined?(Spree::Security::Promotions)
      include Spree::Security::Promotions
    end

    publishes_lifecycle_events

    MATCH_POLICIES = %w(all any)
    UNACTIVATABLE_ORDER_STATES = ['complete', 'awaiting_return', 'returned']

    attr_reader :eligibility_errors, :generate_code

    # Rule types that ration a promotion to one redemption per customer.
    # Extensions add theirs with +=.
    class_attribute :redemption_limiting_rule_types, default: %w[
      Spree::Promotion::Rules::FirstOrder
      Spree::Promotion::Rules::OneUsePerUser
    ]

    #
    # Magic methods
    #
    normalizes :code, :path, :name, with: ->(value) { value&.to_s&.squish&.presence }

    #
    # Enums
    #
    enum :kind, { coupon_code: 0, automatic: 1 }

    #
    # Associations
    #
    belongs_to :promotion_category, optional: true
    # Rules and actions are ordered so they read in creation order:
    # PostgreSQL moves an updated row within unordered results.
    has_many :promotion_rules, -> { order(:id) }, class_name: 'Spree::PromotionRule', autosave: true,
                                                  dependent: :destroy, inverse_of: :promotion
    alias rules promotion_rules
    has_many :promotion_actions, -> { order(:id) }, class_name: 'Spree::PromotionAction', autosave: true,
                                                    dependent: :destroy, inverse_of: :promotion
    alias actions promotion_actions
    has_many :coupon_codes, -> { order(created_at: :asc) }, dependent: :destroy, class_name: 'Spree::CouponCode'
    has_many :order_promotions, class_name: 'Spree::OrderPromotion'
    has_many :orders, through: :order_promotions, class_name: 'Spree::Order'

    after_save :apply_pending_rules_and_actions, if: :pending_rules_or_actions?

    #
    # Callbacks
    #
    before_validation :set_code_to_nil, if: -> { multi_codes? || automatic? }
    before_validation :set_number_of_codes_to_nil, if: -> { automatic? || !multi_codes? }
    before_validation :set_usage_limit_to_nil, if: -> { multi_codes? }
    before_validation :set_kind
    before_validation :downcase_code, if: -> { code.present? }
    before_validation :set_starts_at_to_current_time, if: -> { starts_at.blank? }
    after_commit :generate_coupon_codes, if: -> { multi_codes? }, on: [:create, :update]
    after_commit :remove_coupons, on: :update
    before_destroy :detach_from_open_carts, prepend: true
    before_destroy :not_used?, prepend: true

    #
    # Validations
    #
    validates_associated :rules
    validates :name, presence: true
    validates :usage_limit, numericality: { greater_than: 0, allow_nil: true }
    validates :description, length: { maximum: 255 }, allow_blank: true
    validate :expires_at_must_be_later_than_starts_at, if: -> { starts_at && expires_at }
    validates :code, presence: true, if: -> { coupon_code? && !multi_codes? }
    validates :number_of_codes, numericality: {
      only_integer: true,
      greater_than: 0,
      less_than_or_equal_to: Spree::Config.coupon_codes_total_limit
    }, if: -> { multi_codes? }

    #
    # Scopes
    #
    scope :expired, -> { where('expires_at < ?', Time.current) }
    # Promotions whose redemptions are rationed: by a usage limit, or by a rule
    # that allows one per customer.
    scope :redemption_limited, lambda {
      where(arel_table[:usage_limit].gt(0)).
        or(where(id: Spree::PromotionRule.where(type: redemption_limiting_rule_types).select(:promotion_id)))
    }
    scope :coupons, -> { where(kind: :coupon_code) }
    scope :advertised, -> { where(advertise: true) }
    scope :applied, lambda {
      joins(<<-SQL).distinct
        INNER JOIN spree_order_promotions
        ON spree_order_promotions.promotion_id = #{table_name}.id
      SQL
    }

    #
    # Ransack
    #
    # `name` is whitelisted so the admin global search / command palette can
    # filter via the `name_or_code_cont` predicate without a dedicated scope.
    self.whitelisted_ransackable_attributes = ['name', 'path', 'promotion_category_id', 'code', 'kind', 'starts_at', 'expires_at']
    search_by :name, :code
    self.whitelisted_ransackable_associations = %w[coupon_codes]

    def self.with_coupon_code(coupon_code)
      return nil unless coupon_code.present?

      coupon_code = coupon_code.strip.downcase

      coupons.includes(:promotion_actions).
        where.not(spree_promotion_actions: { id: nil }).
        where(code: coupon_code).or(
          where(id: Spree::CouponCode.where(code: coupon_code).select(:promotion_id))
        ).last
    end

    def self.active
      where('spree_promotions.starts_at IS NULL OR spree_promotions.starts_at < ?', Time.current).
        where('spree_promotions.expires_at IS NULL OR spree_promotions.expires_at > ?', Time.current)
    end

    # The promotion a purchase's PERSISTED coupon code names, which keeps it in
    # candidacy even before it ever applied — the discount activates on the
    # exact recalculation where the cart first qualifies, and deactivates the
    # same way (Shopify-parity for cart-level discount codes). In-memory
    # assignments deliberately don't participate: unsaved codes belong to
    # the explicit PromotionHandler::Coupon path. A batch code counts only
    # while the purchase holds it (see #eligible?).
    #
    # @param purchase [Spree::Cart, Spree::Order]
    # @return [Array<Spree::Promotion>] empty, or the one promotion
    def self.held_by_saved_coupon_code(purchase)
      return [] unless purchase.class.respond_to?(:column_names) && purchase.class.column_names.include?('coupon_code')

      code = purchase.read_attribute(:coupon_code)
      return [] if code.blank?

      promotion = purchase.store.promotions.active.with_coupon_code(code)
      return [] if promotion.nil? || promotion.usage_limit_exceeded?(purchase)

      [promotion]
    end

    def self.order_activatable?(promotable)
      # Carts have no cancellation concept — only placed orders can be canceled.
      promotable && !promotable.completed? && !(promotable.is_a?(Spree::Order) && promotable.canceled?)
    end

    def generate_code=(generating_code)
      if generating_code.to_b
        self.code = random_code
      end
    end

    # Flat-payload writer for `rules`. See
    # {Spree::TypedAssociations#assign_typed_association}.
    def rules=(rows)
      assign_typed_association(:promotion_rules, rows)
    end

    # Mirrors `rules=` for promotion actions.
    def actions=(rows)
      assign_typed_association(:promotion_actions, rows)
    end

    def pending_rules_or_actions?
      @pending_promotion_rules.present? || @pending_promotion_actions.present?
    end

    def active?
      starts_at.present? && starts_at < Time.current && (expires_at.blank? || !expired?)
    end

    def inactive?
      !active?
    end

    def expired?
      !!(starts_at && Time.current < starts_at || expires_at && Time.current > expires_at)
    end

    def all_codes_used?
      coupon_codes.used.count == coupon_codes.count
    end

    def activate(payload)
      order = payload[:order]
      return unless self.class.order_activatable?(order)

      payload[:promotion] = self

      # Track results from actions to see if any action has been taken.
      # Actions should return nil/false if no action has been taken.
      # If an action returns true, then an action has been taken.
      results = actions.map do |action|
        action.perform(payload)
      end
      # If an action has been taken, report back to whatever activated this promotion.
      action_taken = results.include?(true)

      if action_taken
        # connect to the order
        # create the join_table entry.
        order.promotions << self unless order.promotions.include?(self)
        order.save
      end

      action_taken
    end

    # Called when a promotion is removed from the cart
    def deactivate(payload)
      order = payload[:order]
      return unless self.class.order_activatable?(order)

      payload[:promotion] = self

      # Track results from actions to see if any action has been taken.
      # Actions should return nil/false if no action has been taken.
      # If an action returns true, then an action has been taken.
      results = actions.map do |action|
        action.revert(payload) if action.respond_to?(:revert)
      end

      # If an action has been taken, report back to whatever `d this promotion.
      action_taken = results.include?(true)

      if action_taken
        # connect to the order
        # create the join_table entry.
        order.promotions << self unless order.promotions.include?(self)
        order.save
      end

      action_taken
    end

    # called anytime order.recalculate_totals! happens
    def eligible?(promotable, options = {})
      return false if expired? || usage_limit_exceeded?(promotable) || blacklisted?(promotable) || !code_held_by?(promotable)

      !!eligible_rules(promotable, options)
    end

    # eligible_rules returns an array of promotion rules where eligible? is true for the promotable
    # if there are no such rules, an empty array is returned
    # if the rules make this promotable ineligible, then nil is returned (i.e. this promotable is not eligible)
    def eligible_rules(promotable, options = {})
      # Promotions without rules are eligible by default.
      return [] if rules.none?

      specific_rules = rules.select { |rule| rule.applicable?(promotable) }
      return [] if specific_rules.none?

      # Exclusion rules only narrow a promotion: each must hold whatever the
      # match policy, and none counts towards it or picks the lines to discount.
      exclusion_rules, specific_rules = specific_rules.partition(&:exclusion?)
      failed_exclusion_rule = exclusion_rules.find { |rule| !rule.eligible?(promotable, options) }
      if failed_exclusion_rule
        @eligibility_errors = failed_exclusion_rule.eligibility_errors
        return nil
      end
      return [] if specific_rules.none?

      rule_eligibility = Hash[specific_rules.map do |rule|
        [rule, rule.eligible?(promotable, options)]
      end]

      if match_all?
        # If there are rules for this promotion, but no rules for this
        # particular promotable, then the promotion is ineligible by default.
        unless rule_eligibility.values.all?
          @eligibility_errors = specific_rules.map(&:eligibility_errors).detect(&:present?)
          return nil
        end
        specific_rules
      else
        unless rule_eligibility.values.any?
          @eligibility_errors = specific_rules.map(&:eligibility_errors).detect(&:present?)
          return nil
        end

        [rule_eligibility.detect { |_, eligibility| eligibility }.first]
      end
    end

    def products
      rules.where(type: 'Spree::Promotion::Rules::Product').map(&:products).flatten.uniq
    end

    # Locks the rationed promotions that discount a cart or order, or that may
    # start to: the ones attached to it that another now beats, which take
    # over when the winner has run out, and the store's running automatic
    # ones. One pass in id order, so that concurrent checkouts queue instead
    # of deadlocking. Held until the transaction ends, so the next checkout to
    # take the lock counts this one's redemption before deciding whether it
    # still qualifies.
    #
    # @param purchase [Spree::Cart, Spree::Order]
    # @return [Array<Integer>] ids of the promotions locked
    def self.lock_redemptions_for(purchase)
      discounting = redemption_limited.where(id: purchase.discounts.promotion.select(:promotion_id))
      attached = redemption_limited.where(id: purchase.order_promotions.select(:promotion_id))
      automatic = redemption_limited.where(id: where(store_id: purchase.store_id).automatic.active.select(:id))

      discounting.or(attached).or(automatic).order(:id).lock.pluck(:id)
    end

    # Whether this promotion's usage limit, or a rule allowing one redemption
    # per customer, now refuses +promotable+. Under the "any" match policy a
    # failed rule refuses only when no other rule qualifies.
    def redemption_limit_reached?(promotable)
      return true if usage_limit_exceeded?(promotable)

      limit_failed = rules.any? do |rule|
        rule.type.in?(redemption_limiting_rule_types) && rule.applicable?(promotable) && !rule.eligible?(promotable)
      end
      limit_failed && (match_all? || eligible_rules(promotable).nil?)
    end

    def usage_limit_exceeded?(promotable)
      usage_limit.present? && usage_limit > 0 && adjusted_credits_count(promotable) >= usage_limit
    end

    def adjusted_credits_count(promotable)
      own_credits = case promotable
                    when Spree::Cart
                      # Cart-side discount rows carry no order_id and are
                      # never part of credits_count — nothing to subtract.
                      0
                    when Order
                      # A checkout that divided across sellers left a discount
                      # row on every child, so what this promotable already
                      # accounts for is its whole group, not just itself.
                      checkouts_credited(credits.where(order_id: promotable.sibling_order_ids))
                    else
                      checkouts_credited(credits.where(line_item_id: promotable.id))
                    end
      credits_count - own_credits
    end

    def credits
      Spree::Discount.promotion.where(promotion_action_id: actions.map(&:id))
    end

    # How many times this promotion has been redeemed.
    #
    # Counted in checkouts rather than orders: a basket spanning several
    # sellers becomes several orders, each carrying its own discount rows, and
    # counting those as separate uses would spend a limited promotion two or
    # three times over on one customer's single redemption.
    #
    # Only orders that were placed (canceled ones included) and checkouts
    # still completing count. A staff draft holding a code has not used it
    # until it is placed.
    def credits_count
      checkouts_credited(credits)
    end

    # Whether this promotion's discounts stay off +line_item+: its product is
    # never discounted, or one of the promotion's rules excludes it.
    def excludes_line_item?(line_item)
      !line_item.product.discountable? || rules.any? { |rule| rule.excludes?(line_item) }
    end

    # The order lines this promotion may discount.
    def discountable_line_items(order)
      order.line_items.reject { |line_item| excludes_line_item?(line_item) }
    end

    def line_item_actionable?(order, line_item, options = {})
      return false if excludes_line_item?(line_item)

      if eligible?(order, options)
        rules = eligible_rules(order, options)
        if rules.blank?
          true
        else
          rules.send(match_all? ? :all? : :any?) do |rule|
            rule.actionable? line_item
          end
        end
      else
        false
      end
    end

    # @param excluded_orders [Array<Spree::Order>] orders whose own use does
    #   not count — an order asking on its own behalf. Excluding one of a split
    #   checkout's orders excludes its siblings too, since they are one
    #   redemption between them rather than several.
    # @param including_checkouts [Boolean] also count checkouts still being
    #   completed, as the per-customer rules ask: their orders hold the
    #   discount before they are placed, and two completions at once, by
    #   checkout or by staff, must not both qualify
    def used_by?(user, excluded_orders = [], including_checkouts: false)
      # A cart is not an order and has no siblings; it simply has nothing to
      # exclude, since its own discounts carry no order_id.
      excluded_ids = excluded_orders.flat_map { |record| record.try(:sibling_order_ids) || [] }.uniq
      orders = including_checkouts ? user.orders.placed_or_checking_out : user.orders.complete

      orders.joins(:discounts).
        where.not(spree_orders: { id: excluded_ids }).
        where(Spree::Discount.table_name => { promotion_id: id, kind: 'promotion' }).any?
    end

    def name_for_order(order)
      if coupon_code?
        code_for_order(order)
      else
        name
      end.to_s.upcase
    end

    def code_for_order(order)
      if multi_codes?
        coupon_codes.held_by(order).first&.code
      else
        code
      end
    end

    private

    # A batch code discounts only the cart or order holding it, which is what
    # keeps each generated code to a single order. A cart's line item has no
    # order, and the adjuster has asked with the cart before pricing its lines.
    def code_held_by?(order)
      !multi_codes? || order.nil? || coupon_codes.held_by(order).exists?
    end

    # Counts distinct checkouts behind a set of discount rows.
    #
    # An order placed on its own is one checkout; the several orders a split
    # checkout produced are one between them, which is what their shared group
    # identifies. Collapsing on the group is what makes a redemption cost the
    # same whether the customer bought from one seller or four.
    #
    # @param scope [ActiveRecord::Relation<Spree::Discount>]
    # @return [Integer]
    def checkouts_credited(scope)
      orders = Spree::Order.arel_table
      checkout = Arel::Nodes::NamedFunction.new('COALESCE', [orders[:order_group_id], orders[:id]])

      scope.joins(:order).merge(Spree::Order.placed_or_checking_out).distinct.count(checkout)
    end

    def apply_pending_rules_and_actions
      flush_pending_typed_associations(:promotion_rules, :promotion_actions)
    end

    # Runs before the promotion's actions are destroyed, since the carts'
    # discounts are tied back to the promotion through them.
    def detach_from_open_carts
      Spree::Cart.where(id: order_promotions.where.not(cart_id: nil).select(:cart_id)).find_each do |cart|
        Spree::Promotions::DetachFromOwner.call(owner: cart, promotion: self, clear_coupon_code: true)
      end
    end

    def not_used?
      return true if orders.empty?

      errors.add(:base, :promotion_already_used, message: I18n.t('spree.promotion_already_used'))
      throw(:abort)
    end

    def set_kind
      if (code.present? || (multi_codes? && number_of_codes.present?)) && kind == 'automatic'
        self.kind = :coupon_code
      end
    end

    def downcase_code
      self.code = code.downcase.strip
    end

    def set_code_to_nil
      self.code = nil
    end

    def set_usage_limit_to_nil
      self.usage_limit = nil
    end

    def set_number_of_codes_to_nil
      self.number_of_codes = nil
      self.code_prefix = nil
      self.multi_codes = false
    end

    def set_starts_at_to_current_time
      self.starts_at = Time.current
    end

    def generate_coupon_codes
      return if number_of_codes.nil?
      return if number_of_codes <= coupon_codes.count
      return unless saved_change_to_number_of_codes?

      if number_of_codes > Spree::Config.coupon_codes_web_limit
        Spree::CouponCodes::BulkGenerateJob.perform_later(id, number_of_codes - coupon_codes.count)
      else
        Spree::CouponCodes::BulkGenerate.call(promotion: self, quantity: number_of_codes - coupon_codes.count)
      end
    end

    def remove_coupons
      return unless (previous_changes.key?('kind') && previous_changes['kind'][0] == 'coupon_code' && kind == 'automatic') ||
                    (previous_changes.key?('multi_codes') && previous_changes['multi_codes'][0] == true && multi_codes == false)

      coupon_codes.where(deleted_at: nil).update_all(deleted_at: Time.current)
    end

    def blacklisted?(promotable)
      case promotable
      when Spree::LineItem
        !promotable.product.discountable?
      when Spree::Order, Spree::Cart
        # Each exclusion rule may leave a line the others exclude.
        promotable.line_items.any? && discountable_line_items(promotable).empty?
      end
    end

    def match_all?
      match_policy == 'all'
    end

    def expires_at_must_be_later_than_starts_at
      errors.add(:expires_at, :invalid_date_range) if expires_at < starts_at
    end

    def random_code
      coupon_code = loop do
        random_token = SecureRandom.hex(4)
        break random_token unless self.class.exists?(code: random_token)
      end
      coupon_code
    end
  end
end
