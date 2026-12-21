module Spree
  # One entry in the agent-tool registry ({Spree.admin_agent_tools}).
  #
  # A tool is a plain Spree object: a name, a description the model reads, a
  # JSON parameter schema, the permission key that gates it, whether it
  # mutates the store, and an executor. Nothing here knows which client is
  # asking — the MCP server and the dashboard assistant are both adapters
  # over this one registry, so a tool registered once is offered by both.
  #
  # Subclasses implement {#call} and declare their metadata with the class-level
  # DSL:
  #
  #   class Spree::AgentTools::SearchResources < Spree::AgentTool
  #     tool_name 'search_resources'
  #     description 'Search store records.'
  #     permission 'read_products'
  #     param :resource, description: 'What to search', required: true
  #
  #     def call(resource:)
  #       # ...
  #     end
  #   end
  class AgentTool
    # The parameter every generic resource tool takes for a resource that
    # lives under another record, such as an order's items.
    PARENT_ID_DESCRIPTION = 'For a resource reached through another record (describe_resource names ' \
                            'it as parent or listed_under, e.g. an order for its items and claims, a ' \
                            'category for its products): that record\'s id as shown in search results, or ' \
                            'what the merchant calls it — an order\'s number, a product\'s slug, a ' \
                            'customer\'s email'.freeze

    # Declarations live in class attributes rather than plain class-level
    # instance variables so a subclass inherits them. Subclassing a tool to
    # tweak it is the documented extension path, and with bare ivars the
    # subclass would come back `mutating? == false` — writing to the store
    # immediately, with no approval card, no permission gate and no argument
    # validation. Inheritance here is a safety property, not a convenience.
    class_attribute :declared_tool_name, instance_accessor: false
    class_attribute :declared_title, instance_accessor: false
    class_attribute :declared_description, instance_accessor: false
    class_attribute :declared_permission, instance_accessor: false
    class_attribute :declared_mutating, instance_accessor: false, default: false
    class_attribute :declared_audience, instance_accessor: false, default: :admin
    class_attribute :declared_params, instance_accessor: false, default: {}.freeze

    class << self
      # @return [String] the name the model calls this tool by
      def tool_name(value = nil)
        self.declared_tool_name = value if value
        declared_tool_name
      end

      # A short name for people, shown by clients that list tools: "Approve
      # an order" beside `orders_approve`.
      #
      # @return [String, nil]
      def title(value = nil)
        self.declared_title = value if value
        declared_title
      end

      # @return [String] what the tool does, read by the model when choosing
      def description(value = nil)
        self.declared_description = value if value
        declared_description
      end

      # RBAC permission key required to use this tool. A user without it never
      # sees the tool in the list handed to the model.
      #
      # @return [String]
      def permission(value = nil)
        self.declared_permission = value if value
        declared_permission
      end

      # Which surface this tool belongs to: `:admin`, the back office.
      #
      # Declared on the tool rather than inferred from the registry it was
      # pushed into, so filing one in the wrong place is refused at
      # registration. It matters most for the tools that carry no permission
      # of their own — they are gated per resource, and a blank permission
      # reads as "anyone may see this".
      #
      # `:store` is deprecated: no endpoint offers a store tool written in
      # Ruby. Removed in 6.5.
      #
      # @param value [Symbol, nil]
      # @return [Symbol]
      def audience(value = nil)
        if value&.to_sym == :store
          Spree::Deprecation.warn(
            "#{name || 'A tool'} declares `audience :store`, which is deprecated and offers it to no agent: tools " \
            'for shoppers\' agents are part of the @spree/agent-tools package, which the storefront mounts at ' \
            '/mcp. Removed in 6.5.'
          )
        end
        self.declared_audience = value.to_sym if value
        declared_audience
      end

      # Declares that this tool changes store data, so the turn halts for
      # human approval instead of executing.
      #
      # @return [void]
      def mutating!
        self.declared_mutating = true
      end

      # @return [Boolean]
      def mutating?
        declared_mutating == true
      end

      # Declares that this tool only adds — it creates a record or a file and
      # never overwrites, removes or changes the state of one that exists.
      # Every other mutating tool counts as destructive, so a tool that
      # forgets to say is warned about more, never less.
      #
      # Unlike the declarations above, this one is not inherited: a subclass
      # that overrides `call` may well change existing data, so it is
      # destructive until it says otherwise itself.
      #
      # @return [void]
      def additive!
        @additive = true
      end

      # @return [Boolean] whether the tool may overwrite, remove or change
      #   the state of existing data
      def destructive?
        mutating? && @additive != true
      end

      # @param name [Symbol]
      # @param type [Symbol] JSON schema type
      # @param description [String]
      # @param required [Boolean]
      # @param items [Symbol, Array<Symbol>] what an array holds — a JSON
      #   Schema array without it is ambiguous, and a client that validates
      #   arguments against the schema rejects the call before the tool ever
      #   runs. Several types mean each element may be any one of them.
      # @return [void]
      def param(name, type: :string, description: nil, required: false, items: nil)
        # Reassigned rather than mutated, so declaring a param on a subclass
        # does not reach back and change the parent's list.
        self.declared_params = declared_params.merge(
          name => { type: type, description: description, required: required, items: items }
        ).freeze
      end

      # @return [Hash{Symbol => Hash}]
      def params
        declared_params
      end

      # The declared params as JSON Schema, which is what an adapter hands a
      # client. A tool built from an OpenAPI operation overrides this with the
      # operation's own schema, nested properties included.
      #
      # @return [Hash]
      def input_schema
        properties = params.to_h do |name, options|
          property = { 'type' => json_type(options[:type]) }
          property['description'] = options[:description] if options[:description].present?
          # An array must say what it holds: a client validating arguments
          # against the schema refuses the call otherwise.
          property['items'] = items_schema(options[:items]) if property['type'] == 'array'

          [name.to_s, property]
        end

        {
          'type' => 'object',
          'properties' => properties,
          'required' => params.select { |_name, options| options[:required] }.keys.map(&:to_s)
        }
      end

      private

      def items_schema(items)
        types = (Array(items).presence || [:string]).map { |type| { 'type' => json_type(type) } }

        types.one? ? types.first : { 'anyOf' => types }
      end

      # A tool declares Ruby-ish types; JSON Schema wants its own names, and
      # anything unrecognised is a string, which every client can render.
      def json_type(type)
        case type&.to_sym
        when :boolean then 'boolean'
        when :integer then 'integer'
        when :number, :float, :decimal then 'number'
        when :object, :hash then 'object'
        when :array then 'array'
        else 'string'
        end
      end
    end

    # @return [Spree::AgentTools::Context] who is asking, and where
    attr_reader :context

    # @param context [Spree::AgentTools::Context]
    def initialize(context)
      @context = context
    end

    delegate :tool_name, :title, :description, :permission, :mutating?, :destructive?, :params, to: :class

    # Runs the tool. Subclasses implement this with keyword arguments matching
    # their declared params.
    #
    # @return [Hash] the result handed back to the model
    def call(**)
      raise NotImplementedError, 'Agent tools must implement #call'
    end

    # Whether an answer that carries no `:error` still reports something the
    # agent must correct, such as a protocol's own error object. The agent
    # reads it as a normal result, and the call is recorded as refused.
    #
    # @param _result [Hash]
    # @return [Boolean]
    def refused?(_result)
      false
    end

    # One line saying what approving this call would do. It is the entire
    # approval card — the merchant decides on this sentence and nothing else,
    # so every mutating tool should override it with something that reads
    # like an instruction ("Set Blue Shirt to draft"), naming the record
    # rather than its id.
    #
    # The fallback spells the arguments out rather than dumping JSON, so a
    # tool that forgets to override is merely terse instead of unreadable.
    #
    # @param arguments [Hash]
    # @return [String]
    def summary(arguments)
      described = arguments.map { |key, value| "#{key.to_s.humanize.downcase} #{value}" }.join(', ')

      [tool_name.humanize, described.presence].compact.join(': ')
    end

    # Whether the asking user may use this tool at all.
    #
    # @return [Boolean]
    def permitted?
      context.permitted?(permission)
    end

    # A resource the map does not hold, answered with the ones it does.
    #
    # Every tool that takes a resource key refuses the same way: naming what is
    # available is what lets the model correct itself in one step instead of
    # guessing again, and a caller only ever sees resources its own credential
    # may read.
    #
    # @param key [String]
    # @return [Hash]
    def unknown_resource(key)
      {
        error: "Unknown resource #{key.to_s.inspect}. Call describe_resource for the list.",
        available: Spree::AgentTools::ResourceMap.available_for(context).map(&:key)
      }
    end

    protected

    # A resource that lives under a parent — a promotion's rules, an order's
    # payments — has no path of its own to dispatch to, so every tool refuses
    # it the same way: naming the parent and, where the parent carries the
    # rows as an attribute, how to write and read them there. The old answer
    # was the endpoint's 404 for a parent id nobody supplied.
    #
    # @param entry [Spree::AgentTools::ResourceMap::Entry]
    # @param verb [String] 'searched', 'fetched', 'created'…
    # @param action [Symbol] the operation whose path runs under the parent
    # @return [Hash]
    def nested_resource_error(entry, verb, action)
      # A top-level path left unfilled is missing its own id, not a parent.
      return { error: "Pass the id of the #{entry.key.singularize.tr('_', ' ')} to use." } unless entry.nested?(action)

      parent = entry.parent_key(action)
      parent_entry = Spree::AgentTools::ResourceMap.find(parent)
      attribute = parent_entry&.nested_typed_families&.key(entry.model_class)

      owner = parent.singularize.tr('_', ' ')
      sentences = ["#{entry.key} belong to #{owner.match?(/\A[aeiou]/) ? 'an' : 'a'} #{owner} and cannot be #{verb} on their own."]
      # Offered only where one parent id fills the path; a resource nested
      # twice has no generic route.
      reachable = entry.path_for(action, id: 'id', parent_id: 'parent').present?
      sentences << "Pass the #{owner}'s id as parent_id to reach them under it." if reachable
      # Each suggested call is one this caller may actually make; a hint
      # that leads straight to a permission refusal is worse than none.
      readable = parent_entry&.readable_by?(context)
      writable = parent_entry&.write_permission.present? && context.permitted?(parent_entry.write_permission)
      if attribute && writable
        sentences << "Write them in the #{attribute} attribute of #{parent} — describe_resource #{parent} shows the shape and the accepted types."
      end
      if attribute && readable && parent_entry.expandable_associations.include?(attribute)
        sentences << "Read them with get_resource on #{parent} and expand: [\"#{attribute}\"]."
      elsif readable && !attribute
        sentences << "Start from #{parent}: get_resource with expand lists what it carries (describe_resource #{parent} names the options)."
      end

      { error: sentences.join(' '), parent: parent }
    end

    # `value` as a prefixed id when it names a record of one of `keys` the
    # way a merchant would — an order's number, a product's slug, a
    # customer's email — else unchanged, for the endpoint to answer.
    #
    # A value that names records under two of the keys is left as it is
    # rather than guessed at. A prefixed id comes back as it is too, once
    # the lookup has found that it is one.
    #
    # @param keys [String, Array<String>, nil] the resources `value` may name
    # @param value [String, nil]
    # @return [String, nil]
    def resolve_reference(keys, value)
      return value if value.blank?

      matches = Array(keys).filter_map do |key|
        entry = Spree::AgentTools::ResourceMap.find(key)
        Spree::AgentTools::RecordReference.resolve(entry, value, context) if entry
      end.uniq

      matches.one? ? matches.first : value
    end

    # Refuses unless this admin may take `action` on `record`.
    #
    # Holding `write_products` says an admin may edit products; it does not
    # say they may edit *this* one. A host app can narrow that with a
    # record-level rule, and the Admin API honours it — so any tool that
    # changes a record must ask here first. Returns an error the model reads
    # rather than raising, so the assistant explains itself instead of the
    # turn dying.
    #
    # @param action [Symbol]
    # @param record [Object]
    # @return [Hash, nil] an error result to return, or nil when allowed
    def unauthorized(action, record)
      return if context.can?(action, record)

      { error: "You do not have permission to #{action} this #{record.class.name.demodulize.underscore.humanize.downcase}." }
    end
  end
end
