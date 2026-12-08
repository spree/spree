module Spree::RansackableAttributes
  extend ActiveSupport::Concern

  # Ransack `auth_object` values for callers outside the back office. The
  # allowlists below were written for staff; a shopper or a seller filtering
  # on them would get a yes/no answer about data their responses never show.
  RESTRICTED_AUDIENCES = %i[store seller].freeze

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

    # `{ 'orders' => 'store_orders' }` — an association the back office
    # filters under one name and reads through another, which holds only the
    # current store's rows. Searches are rewritten onto it (see {.ransack}).
    class_attribute :ransackable_association_aliases, default: {}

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
      if Spree::RansackableAttributes.restricted_audience?(auth_object)
        return [] unless auth_object.to_sym == :store

        return storefront_ransackable_associations.map { |name| storefront_ransackable_association_aliases.fetch(name, name) }
      end

      # The aliased names stay allowed too: a filter that reaches this model
      # through another one (`customer_orders_number_eq`) is not rewritten.
      base = whitelisted_ransackable_associations || []
      base | ransackable_association_aliases.values_at(*base).compact | Spree.ransack.custom_associations_for(self)
    end

    def self.ransack(params = {}, options = {})
      unless Spree::RansackableAttributes.restricted_audience?(options[:auth_object])
        aliases = ransack_association_rewrites
        params = Spree::RansackableAttributes.alias_associations(params, aliases) if aliases.any?
      end

      super
    end

    # This model's association aliases, plus those of the models it filters
    # through one hop away (`customer_orders` → `customer_store_orders`).
    #
    # @return [Hash{String => String}]
    def self.ransack_association_rewrites
      (whitelisted_ransackable_associations || []).each_with_object(ransackable_association_aliases.dup) do |name, rewrites|
        reflection = reflect_on_association(name.to_sym)
        next if reflection.nil? || reflection.polymorphic? || !reflection.klass.respond_to?(:ransackable_association_aliases)

        reflection.klass.ransackable_association_aliases.each { |from, to| rewrites["#{name}_#{from}"] = "#{name}_#{to}" }
      end
    end

    def self.ransackable_attributes(auth_object = nil)
      base = default_ransackable_attributes.select { |attribute| ransack_attribute_defined?(attribute) }
      base |= whitelisted_ransackable_attributes || []
      base |= Spree.ransack.custom_attributes_for(self)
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

  # Renames association prefixes in Ransack conditions and sorts
  # (`orders_number_eq` → `store_orders_number_eq`), at the start of a key or
  # after a combinator. Attribute names given as values — sorts (`s`, as a
  # string, a list or `{ name:, dir: }` hashes) and the structured condition
  # form's `name` — are renamed too; any other value is left alone.
  #
  # @param params [Hash, Array, String, nil]
  # @param aliases [Hash{String => String}]
  # @param names [Boolean] whether string values are attribute names
  def self.alias_associations(params, aliases, names: false)
    params = params.to_unsafe_h if params.respond_to?(:to_unsafe_h)

    case params
    when Hash
      params.each_with_object({}) do |(key, value), aliased|
        aliased[alias_association_name(key, aliases)] = alias_associations(value, aliases, names: %w[s name].include?(key.to_s))
      end
    when Array then params.map { |value| alias_associations(value, aliases, names: names) }
    when String, Symbol then names ? alias_association_name(params, aliases) : params
    else params
    end
  end

  def self.alias_association_name(name, aliases)
    pattern = /(\A|_or_|_and_)(#{Regexp.union(aliases.keys)})_/
    name.to_s.gsub(pattern) { "#{Regexp.last_match(1)}#{aliases[Regexp.last_match(2)]}_" }
  end
  private_class_method :alias_association_name

  # @param auth_object [Symbol, nil] the Ransack auth object a search ran with
  # @return [Boolean] whether it names a caller outside the back office
  def self.restricted_audience?(auth_object)
    auth_object.respond_to?(:to_sym) && RESTRICTED_AUDIENCES.include?(auth_object.to_sym)
  end
end
