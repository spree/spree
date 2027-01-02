module Spree
  # STI base for order routing rules. Subclasses live in
  # app/models/spree/order_routing/rules/ and implement #rank(order, locations).
  #
  # Plugins extend the engine by defining a new subclass:
  #
  #   class AcmeFresh::OrderRouting::RefrigeratedRule < Spree::OrderRoutingRule
  #     preference :max_temp_c, :integer, default: 4
  #
  #     def rank(order, locations)
  #       # ... return Array<LocationRanking>
  #     end
  #   end
  #
  # See docs/plans/6.0-order-routing.md.
  class OrderRoutingRule < Spree.base_class
    include Spree::TypeLabels

    self.type_labels_scope = 'spree.order_routing_rule_types'

    self.table_name = 'spree_order_routing_rules'

    # `rank` is integer (lower = better) when the rule has an opinion,
    # nil to abstain (the reducer skips abstaining rankings).
    LocationRanking = Struct.new(:location, :rank, keyword_init: true)

    has_prefix_id :orule

    include Spree::SingleStoreResource
    include Spree::HasListPosition

    belongs_to :channel, class_name: 'Spree::Channel'

    attribute :active, :boolean, default: true

    # acts_as_list only assigns bottom positions in before_create — too late
    # for the presence validation below, so API creates without an explicit
    # position would 422. Default to the end of the channel's list instead.
    before_validation :set_position_to_end, on: :create, if: -> { position.blank? && channel.present? }

    validates :type, presence: true
    # One instance of each rule kind per channel — a duplicate signal would
    # either be a no-op or fight itself in the reducer walk.
    validates :type, uniqueness: { scope: [:channel_id, *spree_base_uniqueness_scope] }
    validates :position, presence: true, numericality: { only_integer: true }
    validate :channel_belongs_to_store

    scope :active, -> { where(active: true) }
    scope :for_channel, ->(channel) { where(channel_id: channel.id) }

    acts_as_list scope: :channel_id

    self.whitelisted_ransackable_attributes = %w[type position active store_id channel_id]

    validate :type_must_be_registered

    # Subclasses override. Returns an Array<LocationRanking> — one per location,
    # with rank=nil to abstain.
    #
    # @param order     [Spree::Order]
    # @param locations [Array<Spree::StockLocation>]
    # @return [Array<LocationRanking>]
    def rank(_order, _locations)
      raise NotImplementedError, "#{self.class} must implement #rank(order, locations)"
    end

    # The rule a full ranking of +locations+ asks, possibly many times, each time
    # with fewer of them left. Override it when #rank reads data that one query
    # can load for every candidate: return a copy that remembers the candidates,
    # never self, so nothing loaded outlives the ranking.
    #
    # @param _locations [Array<Spree::StockLocation>] every location to be ranked
    # @return [Spree::OrderRoutingRule]
    def for_candidates(_locations)
      self
    end

    registers_subclasses_via { Spree.order_routing.rules }

    private

    def set_position_to_end
      self.position = bottom_position_in_list + 1
    end

    # The +type+ presence validation already covers blank; here we only reject
    # a present-but-unregistered STI type so arbitrary class names can't be
    # persisted via the +type+ column.
    def type_must_be_registered
      return if type.blank?
      return if Spree.order_routing.rules.any? { |rule| rule.to_s == type }

      errors.add(:type, :invalid_order_routing_rule, message: I18n.t('spree.errors.messages.invalid_order_routing_rule'))
    end

    def channel_belongs_to_store
      return if channel.nil? || store_id.nil?
      return if channel.store_id == store_id

      errors.add(:channel, :channel_store_mismatch, message: I18n.t('spree.errors.messages.channel_store_mismatch'))
    end
  end
end
