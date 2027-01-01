module Spree::RansackableAttributes
  extend ActiveSupport::Concern

  # Ransack `auth_object` values for callers outside the back office. The
  # allowlists below were written for staff; a shopper or a seller filtering
  # on them would get a yes/no answer about data their responses never show.
  #
  # A back-office caller whose permissions cover only some records, such as
  # an API key with one scope, is an object answering `may_filter?(model)`. A
  # model it may not read offers it no attribute and no association, so a
  # filter or a sort cannot reach that model's records through another one.
  # One that also answers `may_filter_attribute?(model, name)` is offered only
  # the attributes it allows, such as a variant's cost without product access.
  RESTRICTED_AUDIENCES = %i[store seller].freeze

  # Column types a text match (`_cont`, `_start`, `_end`, `_matches` and their
  # negations) can run on. Anything else is refused before it reaches SQL.
  TEXT_TYPES = %i[string text citext].freeze

  # Raised for a filter that cannot run, such as a text match on a number.
  class InvalidFilter < StandardError
    # @return [String] the filter as the caller sent it, e.g. `amount_not_cont`
    attr_reader :filter

    def initialize(filter, message)
      @filter = filter
      super(message)
    end
  end

  included do
    class_attribute :whitelisted_ransackable_associations
    class_attribute :whitelisted_ransackable_attributes
    class_attribute :whitelisted_ransackable_scopes

    # `{ 'price_between' => %w[decimal decimal], 'in_categories' => { list: 'id' } }`
    # — the arguments a ransackable scope takes, which Ruby cannot report for
    # a `scope` lambda. A scope taking none is `'boolean'`; an undeclared one
    # is published as taking one text value.
    class_attribute :ransackable_scope_types, default: {}

    # Associations the Store API may filter through. Empty by default: every
    # hop is a join into data the storefront was never meant to query, and a
    # join back to the model it came from lets one filter chain them forever.
    class_attribute :storefront_ransackable_associations, default: []

    # `{ 'categories' => 'storefront_categories' }` — an association the Store
    # API filters under one name and reads through another, which holds only
    # what a storefront may see. The Store API maps the predicates onto it.
    class_attribute :storefront_ransackable_association_aliases, default: {}

    # `{ store: [...], seller: [...] }` — attributes and scopes a restricted
    # audience may not filter on, although staff may.
    class_attribute :private_ransackable_attributes, default: {}
    class_attribute :private_ransackable_scopes, default: {}

    # Attributes the `search` filter matches, set with {.search_by}.
    class_attribute :search_attributes, default: [], instance_accessor: false

    class_attribute :default_ransackable_attributes
    # `position` is included so any `acts_as_list` model is sortable by it
    # without each subclass having to opt in. Each one is offered only where
    # the model has it, since filtering on a missing column fails in SQL.
    self.default_ransackable_attributes = %w[id name updated_at created_at position]

    def self.ransackable_associations(auth_object = nil)
      return [] if Spree::RansackableAttributes.withheld?(self, auth_object)

      if Spree::RansackableAttributes.restricted_audience?(auth_object)
        return [] unless auth_object.to_sym == :store

        return storefront_ransackable_associations.map { |name| storefront_ransackable_association_aliases.fetch(name, name) }
      end

      names = (whitelisted_ransackable_associations || []) | Spree.ransack.custom_associations_for(self)
      return names unless auth_object.respond_to?(:may_filter?)

      # Left out here as well as on the model it leads to, or a sort through
      # it would still join that model's rows and repeat this one per row.
      names.reject do |name|
        target = reflect_on_association(name)
        target && !target.polymorphic? && Spree::RansackableAttributes.withheld?(target.klass, auth_object)
      end
    end

    # PostgreSQL has no ILIKE for numbers, dates or ids, so `amount_cont`
    # failed in SQL and answered the request with a 500.
    def self.ransack(params = {}, options = {})
      super.tap { |search| Spree::RansackableAttributes.refuse_text_matches_on_non_text!(search.base) }
    end

    def self.ransackable_attributes(auth_object = nil)
      return [] if Spree::RansackableAttributes.withheld?(self, auth_object)

      base = default_ransackable_attributes.select { |attribute| ransack_attribute_defined?(attribute) }
      base |= whitelisted_ransackable_attributes || []
      base |= Spree.ransack.custom_attributes_for(self)
      return base.select { |name| auth_object.may_filter_attribute?(self, name) } if auth_object.respond_to?(:may_filter_attribute?)
      return base unless Spree::RansackableAttributes.restricted_audience?(auth_object)

      base - Array(private_ransackable_attributes[auth_object.to_sym])
    end

    def self.ransackable_scopes(auth_object = nil)
      base = (whitelisted_ransackable_scopes || []).map(&:to_s)
      base |= Spree.ransack.custom_scopes_for(self).map(&:to_s)
      base |= %w[search] if search_attributes.any? && search_attributes.all? { |path| ransackable_path?(path, auth_object) }
      return base unless Spree::RansackableAttributes.restricted_audience?(auth_object)

      base - Array(private_ransackable_scopes[auth_object.to_sym])
    end

    def self.ransack_attribute_defined?(attribute)
      attribute_names.include?(attribute) || _ransackers.key?(attribute) || attribute_aliases.key?(attribute) ||
        (respond_to?(:translatable_fields) && translatable_fields.map(&:to_s).include?(attribute))
    end
    private_class_method :ransack_attribute_defined?

    # Declares the `search` filter (`q[search]=term`): a case-insensitive
    # partial match on any of the given attributes, which may reach through
    # associations (`variant_sku`). It runs as Ransack's `_cont` on those
    # attributes, so translated names match in the current locale. An
    # audience that may not filter on every one of them does not get it.
    #
    #   search_by :name, :code
    #
    # @param attributes [Array<Symbol, String>]
    def self.search_by(*attributes)
      self.search_attributes = attributes.map(&:to_s).freeze
      scope :search, ->(query) {
        query.blank? ? all : ransack("#{search_attributes.join('_or_')}_cont" => query.to_s.strip).result
      }
    end

    # Whether an attribute, or one reached through associations
    # (`variant_product_name`), is filterable by this audience.
    #
    # @param path [String]
    # @param auth_object [Symbol, nil]
    # @return [Boolean]
    def self.ransackable_path?(path, auth_object = nil, depth = 0)
      return true if ransackable_attributes(auth_object).include?(path)
      return false if depth >= 2

      ransackable_associations(auth_object).any? do |name|
        next false unless path.start_with?("#{name}_")

        reflection = reflect_on_association(name.to_sym)
        next false if reflection.nil? || reflection.polymorphic? || !reflection.klass.respond_to?(:ransackable_path?)

        reflection.klass.ransackable_path?(path.delete_prefix("#{name}_"), auth_object, depth + 1)
      end
    end

    # Whether a path reaches an attribute through associations (`customer_email`)
    # that each lead to a single record, so joining them repeats no row.
    #
    # @param path [String]
    # @return [Boolean]
    def self.ransack_path_to_one?(path)
      return false if ransackable_attributes.include?(path)

      ransackable_associations.any? do |name|
        next false unless path.start_with?("#{name}_")

        reflection = reflect_on_association(name.to_sym)
        next false if reflection.nil? || reflection.polymorphic? || reflection.collection?

        target = reflection.klass
        rest = path.delete_prefix("#{name}_")
        next false unless target.respond_to?(:ransack_path_to_one?)

        target.ransackable_attributes.include?(rest) || target.ransack_path_to_one?(rest)
      end
    end

    # Whether sorting by a path joins an association with many records
    # (`variants_sku`), which repeats rows. Ransack joins an association even
    # when the rest of the path is unknown, so that counts too.
    #
    # @param path [String]
    # @param auth_object [Symbol, nil]
    # @return [Boolean]
    def self.ransack_path_to_many?(path, auth_object = nil)
      return false if ransackable_attributes(auth_object).include?(path)

      ransackable_associations(auth_object).any? do |name|
        next false unless path.start_with?("#{name}_")

        reflection = reflect_on_association(name.to_sym)
        next false if reflection.nil? || reflection.polymorphic?
        next true if reflection.collection?

        target = reflection.klass
        target.respond_to?(:ransack_path_to_many?) && target.ransack_path_to_many?(path.delete_prefix("#{name}_"), auth_object)
      end
    end
  end

  # In `class_methods`, not `included`, so a model that opts a scope out of
  # Ransack's cast can extend the list with `super`.
  class_methods do
    # The arguments a ransackable scope takes: what the model or
    # `Spree.ransack.add_scope` declared, else what its signature shows. A
    # `scope` lambda hides its signature, so an undeclared one reads as text.
    #
    # @param scope [String, Symbol]
    # @return [String, Array<String>, Hash] one kind, a list of kinds
    #   (positional arguments), or `{ 'list' => kind }` for any number of them
    def ransackable_scope_type(scope)
      declared_ransackable_scope_types.fetch(scope.to_s) do
        Spree::RansackableAttributes.scope_type_from_signature(method(scope))
      end
    end

    # Ransack turns `1`, `t` and `true` into `true`, and `0`, `f` and `false`
    # into `false`, before calling a scope, and skips a scope given `false`.
    # Only a flag wants that: a search for "1" must reach `search` as "1". A
    # `scope` lambda declared without a type keeps the cast, since nothing
    # shows whether it takes a value at all.
    #
    # @return [Array<String>]
    def ransackable_scopes_skip_sanitize_args
      declared = declared_ransackable_scope_types
      ransackable_scopes.map(&:to_s).select do |scope|
        next false unless respond_to?(scope)

        signature = method(scope)
        next false if !declared.key?(scope) && Spree::RansackableAttributes.signature_hidden?(signature)

        declared.fetch(scope) { Spree::RansackableAttributes.scope_type_from_signature(signature) }.to_s != 'boolean'
      end
    end

    private

    def declared_ransackable_scope_types
      declared = search_attributes.any? ? { 'search' => 'text' } : {}
      declared.merge(ransackable_scope_types.stringify_keys, Spree.ransack.custom_scope_types_for(self).stringify_keys)
    end
  end

  # What a method's signature says about the arguments a scope takes.
  #
  # @param method [Method]
  # @return [String, Array<String>, Hash]
  def self.scope_type_from_signature(method)
    return 'text' if signature_hidden?(method)

    parameters = method.parameters
    return { 'list' => 'text' } if parameters.any? { |type, _| type == :rest }

    required = parameters.count { |type, _| type == :req }
    case required
    when 0 then 'boolean'
    when 1 then 'text'
    else Array.new(required, 'text')
    end
  end

  # A `scope` lambda is reached through a wrapper taking `(*args, **)`, which
  # says nothing about the arguments the lambda takes. A named `**options` is
  # a real signature.
  #
  # @param method [Method]
  # @return [Boolean]
  def self.signature_hidden?(method)
    method.parameters.any? { |type, name| type == :keyrest && name == :** }
  end

  # @param grouping [Ransack::Nodes::Grouping]
  # @raise [InvalidFilter] for a text match on an attribute that is not text
  def self.refuse_text_matches_on_non_text!(grouping)
    grouping.conditions.each do |condition|
      arel_predicate = condition.predicate&.arel_predicate
      next unless arel_predicate.is_a?(String) && arel_predicate.include?('match')

      attribute = condition.attributes.find { |candidate| candidate.type && TEXT_TYPES.exclude?(candidate.type.to_sym) }
      next unless attribute

      raise InvalidFilter.new(condition.key, I18n.t('spree.errors.messages.text_filter_on_non_text',
                                                    filter: condition.key, predicate: condition.predicate.name, attribute: attribute.name))
    end
    grouping.groupings.each { |nested| refuse_text_matches_on_non_text!(nested) }
  end

  # Whether a search kept less of its query than the same query run for the
  # back office. Ransack leaves out a condition, a sort or a scope the audience
  # may not use, without a word.
  #
  # @param search [Ransack::Search] the query as its audience ran it
  # @param whole [Ransack::Search] the same query run with no audience
  # @param keys [Array<String, Symbol>] the query's own keys, which name its scopes
  # @return [Boolean]
  def self.narrowed?(search, whole, keys)
    lost_scopes = whole.klass.ransackable_scopes - search.klass.ransackable_scopes(search.context.auth_object)
    kept_of(search) != kept_of(whole) || lost_scopes.intersect?(keys.map(&:to_s))
  end

  # @param search [Ransack::Search]
  # @return [Array] the conditions and sorts the search runs. A sort the
  #   audience may not use stays listed and is skipped when the search runs.
  def self.kept_of(search)
    [kept_conditions(search.base), search.sorts.select(&:valid?).map { |sort| [sort.name, sort.dir] }]
  end

  # @param grouping [Ransack::Nodes::Grouping]
  # @return [Array]
  def self.kept_conditions(grouping)
    [grouping.combinator,
     grouping.conditions.map { |condition| [condition.attributes.map(&:name), condition.predicate&.name, condition.combinator] },
     grouping.groupings.map { |nested| kept_conditions(nested) }]
  end

  # @param model [Class]
  # @param auth_object [Object, nil] the Ransack auth object a search ran with
  # @return [Boolean] whether the caller may not filter on this model at all
  def self.withheld?(model, auth_object)
    auth_object.respond_to?(:may_filter?) && !auth_object.may_filter?(model)
  end

  # @param auth_object [Symbol, nil] the Ransack auth object a search ran with
  # @return [Boolean] whether it names a caller outside the back office
  def self.restricted_audience?(auth_object)
    auth_object.respond_to?(:to_sym) && RESTRICTED_AUDIENCES.include?(auth_object.to_sym)
  end
end
