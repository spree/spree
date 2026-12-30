module Spree
  module AgentTools
    # Who is asking, and where. Every tool executes inside one of these, so a
    # tool can never reach data the caller could not reach through the Admin
    # API: lookups scope through {#store}, and {#permitted?} decides which
    # tools the model is even offered.
    #
    # Two kinds of caller, because the registry serves two adapters. The
    # dashboard assistant asks on behalf of a signed-in admin, so its context
    # carries a user and that user's ability. The MCP server asks on behalf of
    # a secret API key, so its context carries the key and the key's scopes.
    # Whichever it is, {#principal} is the thing that acted — which is what a
    # workflow records as the canceller or approver.
    #
    #   Context.new(store: store, user: admin)
    #   Context.new(store: store, api_key: key)
    class Context
      # @return [Spree::Store]
      attr_reader :store

      # @return [Object, nil] the signed-in admin ({Spree.admin_user_class}),
      #   or nil when a key is asking
      attr_reader :user

      # @return [Spree::ApiKey, nil] the authenticating key — secret for the
      #   back office, publishable for the storefront — or nil when
      #   an admin is asking
      attr_reader :api_key

      # @return [Spree::Ability, nil] the user's ability; nil for a key, whose
      #   authority is its scopes
      attr_reader :ability

      # @param store [Spree::Store]
      # @param user [Object, nil] a {Spree.admin_user_class} record
      # @param api_key [Spree::ApiKey, nil] a secret key, or a storefront's
      #   publishable key, whose tools declare no permission
      # @param ability [Spree::Ability, nil] defaults to the user's ability for
      #   this store — abilities are store-scoped, so the store must be passed
      # @param granted_scopes [Array<String>, nil] when the caller acts for a
      #   user through a delegated grant (an OAuth token), the scopes that
      #   grant carries. They *narrow* the user's own authority and can never
      #   widen it, so a merchant who consented to reading products does not
      #   hand over everything their role could do.
      # @return [Hash] the Rack headers the caller authenticated with, which a
      #   dispatched Admin API call repeats verbatim. Empty for a caller that
      #   arrived without a request — a job, a console, a spec — which can
      #   only reach tools that do not dispatch.
      attr_reader :request_headers

      # @return [Hash] Rack environment entries a dispatched call carries
      #   beside its headers, set by the endpoint the caller reached, such as
      #   facts about a shopper's agent. Only code in this process sets them.
      attr_reader :rack_env

      # @return [Spree::AgentTools::CallLog, nil] what records this caller's
      #   tool calls, when an adapter does
      attr_accessor :call_log

      # @return [Boolean] whether the next Admin API call {ApiDispatch} makes
      #   is already counted against the caller's rate limit
      attr_accessor :next_dispatch_counted

      def initialize(store:, user: nil, api_key: nil, ability: nil, granted_scopes: nil,
                     request_headers: {}, rack_env: {})
        raise ArgumentError, 'Spree::AgentTools::Context needs a user or an api_key' if user.nil? && api_key.nil?

        @store = store
        @user = user
        @api_key = api_key
        @granted_scopes = granted_scopes
        @request_headers = request_headers.to_h
        @rack_env = rack_env.to_h
        @ability = ability || (Spree::Dependencies.ability_class.constantize.new(user, store: store) if user)
      end

      # Who acted, for workflows that record it (`canceler:`, `approver:`,
      # `created_by:`). An admin user or an API key — both are registered in
      # `Spree.actor_classes`, so either can be stored polymorphically.
      #
      # @return [Object]
      def principal
        user || api_key
      end

      # @return [Boolean] whether a signed-in admin is asking
      def user_principal?
        user.present?
      end

      # Narrows a relation to the records this caller may act on, the same way
      # an Admin API controller does.
      #
      # For an admin, permission keys answer "may they touch products at all";
      # they do not answer "which products". A host app that registers a
      # record-level rule (`can :read, Spree::Order, seller_id: ...`) is
      # honoured by the Admin API, and must be honoured here too.
      #
      # For a key there is no record-level filter to apply: a secret key's
      # authority is its scopes, and the store is the whole tenancy answer —
      # exactly how the Admin API treats key requests today.
      #
      # @param relation [ActiveRecord::Relation]
      # @param action [Symbol]
      # @return [ActiveRecord::Relation]
      def accessible(relation, action = :show)
        return relation unless user_principal?
        return relation unless relation.respond_to?(:accessible_by)

        relation.accessible_by(ability, action)
      end

      # Whether this caller may take an action on a specific record.
      #
      # Checked at execution rather than at proposal time: an approval card may
      # be decided minutes later, and roles can change in between. A key holds
      # no record-level rules, so its scope check is the whole answer.
      #
      # @param record [Object]
      # @param action [Symbol]
      # @return [Boolean]
      def can?(action, record)
        return true unless user_principal?
        # A delegated grant narrows what the user may do here, so a record
        # check has to honour it too: being offered a tool is not permission
        # to use it on a record the grant does not cover.
        return false unless granted_for?(action, record)

        ability.can?(action, record)
      end

      # Whether the grant covers an action on this record's resource. A
      # context without a grant is the user acting directly and is unlimited
      # by this; a grant that names no scope for the resource refuses.
      #
      # @return [Boolean]
      def granted_for?(action, record)
        return true if @granted_scopes.nil?

        scope = Spree.permissions.scope_for_resource(record.is_a?(Class) ? record : record.class)
        return true if scope.nil?

        # A write key always expands to its read key, so checking the one the
        # action needs is the whole answer.
        kind = %i[read show index].include?(action.to_sym) ? 'read' : 'write'
        permission_keys.include?("#{kind}_#{scope.name}")
      end

      # Whether the caller holds a permission a tool *declares*.
      #
      # @param permission_key [String, nil]
      # @return [Boolean]
      def permitted?(permission_key)
        return true if permission_key.blank?

        key = permission_key.to_s
        # An unregistered key can never be held, so a typo would silently hide a
        # tool forever. Fail loudly in development instead.
        if !Spree.permissions.key?(key) && (defined?(Rails) && Rails.env.local?)
          raise ArgumentError, "Agent tool declares unknown permission key #{key.inspect}"
        end

        permission_keys.include?(key)
      end

      # Whether the caller holds a permission computed at call time — an
      # export's or import's own scope, which comes from whichever subclass
      # the caller named.
      #
      # Unlike {#permitted?} this refuses an unregistered key rather than
      # raising on it: a tool's declaration is ours to get right, but a host
      # app's export subclass may derive a key outside the catalog, and an
      # agent asking for it should be told no, not crash the request.
      #
      # @param permission_key [String, nil]
      # @return [Boolean]
      def holds?(permission_key)
        return true if permission_key.blank?

        key = permission_key.to_s
        return false unless Spree.permissions.key?(key)

        permission_keys.include?(key)
      end

      # The catalog keys this caller holds, in the one currency both gates
      # speak: an admin's activated role keys, or a secret key's scopes
      # expanded the way the Admin API expands them (`write_x` implies
      # `read_x`, `read_all` and `write_all` fan out over the catalog).
      #
      # The `respond_to?` guard on the ability is house style:
      # `Spree::Dependencies.ability_class` is swappable and a custom class
      # need not implement it.
      #
      # @return [Array<String>]
      def permission_keys
        @permission_keys ||=
          if user_principal?
            held = ability.respond_to?(:permission_keys) ? Array(ability.permission_keys).map(&:to_s) : []
            @granted_scopes.nil? ? held : held & Spree.permissions.expand_keys(@granted_scopes)
          else
            Spree.permissions.expand_keys(api_key.scopes)
          end
      end
    end
  end
end
