# frozen_string_literal: true

module Spree
  class CollectionRule < Spree.base_class
    include Spree::TypeLabels

    self.type_labels_scope = 'spree.collection_rule_types'

    has_prefix_id :crule

    MATCH_POLICIES = %w[is_equal_to is_not_equal_to contains does_not_contain greater_than less_than starts_with ends_with].freeze

    belongs_to :collection, class_name: 'Spree::Collection', inverse_of: :rules, touch: true

    validates :type, presence: true
    validates :value, presence: true, if: -> { self.class.value_required? }
    validates :match_policy, presence: true, inclusion: { in: ->(rule) { rule.class.match_policies } }

    # In the rule's transaction, so the flag and the rules never disagree.
    # Not when the collection takes its rules with it.
    after_destroy :collection_rules_changed, unless: :destroyed_by_association
    after_save :collection_rules_changed, if: -> { saved_changes.keys.intersect?(%w[type value match_policy preferences]) }

    delegate :store, to: :collection

    validate :type_must_be_registered

    registers_subclasses_via { Rails.application.config.spree.collection_rules }

    # What a rule type reads about a product (`:tags`, `:prices`, `:stock`).
    # A write that changes one of these names it to
    # Spree::Product#auto_match_collections, which re-checks the collections
    # using a rule type that reads it. A write path never names a rule type,
    # and a new rule type only declares what it reads. A type that declares
    # nothing is re-checked on every change, as all were before 6.1.
    class_attribute :product_facts, instance_writer: false, default: [].freeze

    # @param facts [Array<Symbol>]
    # @return [void]
    def self.reads(*facts)
      self.product_facts = facts.freeze
    end

    # @param facts [Array<Symbol, String>]
    # @return [Array<Class>] the registered rule types that read any of the facts
    def self.reading(facts)
      facts = Array(facts).map(&:to_sym)
      registered_subclasses.select { |rule_type| rule_type.product_facts.empty? || rule_type.product_facts.intersect?(facts) }
    end

    # The relations this rule type accepts. Subclasses narrow it; the
    # dashboard offers only these, and saving any other is refused.
    #
    # @return [Array<String>]
    def self.match_policies
      %w[is_equal_to is_not_equal_to contains does_not_contain]
    end

    # @return [Boolean] false for a rule type that takes no value (in stock)
    def self.value_required?
      true
    end

    # What the `/collection_rules/types` endpoint lists for each type,
    # beside its label and preference schema.
    #
    # @return [Array<Hash>]
    def self.types_listing
      subclasses_with_preference_schema.map do |entry|
        klass = registered_subclasses.find { |subclass| subclass.api_type == entry[:type] }
        entry.merge(match_policies: klass.match_policies, value_required: klass.value_required?)
      end
    end

    # The value as the API reads and writes it. Rule types whose value names
    # a record answer its prefixed id.
    #
    # @return [String, nil]
    def api_value
      value
    end

    private

    def negated?
      match_policy.in?(%w[is_not_equal_to does_not_contain])
    end

    # The case-insensitive LIKE pattern for a text relation, wildcards in the
    # value escaped (match with `'\\'` as the escape character).
    def like_pattern
      term = self.class.sanitize_sql_like(value.to_s)

      case match_policy
      when 'contains', 'does_not_contain' then "%#{term}%"
      when 'starts_with' then "#{term}%"
      when 'ends_with' then "%#{term}"
      else term
      end
    end

    # Applies a positive condition, or its negation, to the scope.
    def match(scope, matching)
      negated? ? scope.where.not(id: matching.reselect(:id)) : scope.where(id: matching.reselect(:id))
    end

    # Guards against an arbitrary class name reaching the STI `type` column
    # through the API.
    def type_must_be_registered
      return if type.blank?
      return if Rails.application.config.spree.collection_rules.any? { |rule| rule.to_s == type }

      errors.add(:type, :invalid_collection_rule, message: I18n.t('spree.errors.messages.invalid_collection_rule'))
    end

    def collection_rules_changed
      collection.sync_automatic!
      collection.regenerate_after_commit
    end
  end
end
