module Spree
  module Api
    module V3
      # Per-resource scope check for Admin API requests authenticated via API key.
      # JWT-authenticated admin users bypass this and rely on CanCanCan abilities.
      #
      # Controllers declare their scope:
      #
      #   class Spree::Api::V3::Admin::OrdersController < ResourceController
      #     scoped_resource :orders
      #   end
      #
      # The before_action maps the action to a `read_*` (index/show) or `write_*`
      # (everything else, including custom member actions) scope and verifies the
      # API key carries it.
      #
      # See docs/plans/5.5-admin-api-key-scopes.md.
      module ScopedAuthorization
        extend ActiveSupport::Concern

        READ_ACTIONS = %w[index show].freeze

        class MissingScopedResource < StandardError
          def initialize(controller_class)
            super("#{controller_class} must declare `scoped_resource :name` " \
                  '(or `skip_scope_check!` for endpoints exempt from scope checks).')
          end
        end

        class_methods do
          # `also:` names further resources the action needs, for an endpoint
          # that writes across two permissions — applying a customer's store
          # credit to an order spends the credit and changes the order, so it
          # needs both keys.
          def scoped_resource(name, also: nil)
            self._scoped_resource = name.to_sym
            self._also_scoped_resources = Array(also).map(&:to_sym)
            self._scope_check_skipped = false
          end

          # Opt out of scope checks — for the whole controller (auth, me,
          # tags, etc.) or for specific actions (`only: :index`) when an
          # action authorizes another way, e.g. by filtering its collection
          # per-type (exports).
          #
          # `jwt_only: true` narrows the exemption to JWT staff: secret API
          # keys still have their scope enforced. Use it for shell data a
          # signed-in staff member reads to render the dashboard (the store
          # itself) but which a scope-limited integration key has no business
          # reading outside its granted scope.
          def skip_scope_check!(only: nil, jwt_only: false)
            self._scope_check_skip_jwt_only = jwt_only

            if only
              self._scope_check_skipped_actions = Array(only).map(&:to_s)
            else
              self._scope_check_skipped = true
            end
          end
        end

        included do
          class_attribute :_scoped_resource, instance_accessor: false
          class_attribute :_also_scoped_resources, instance_accessor: false, default: []
          class_attribute :_scope_check_skipped, instance_accessor: false, default: false
          class_attribute :_scope_check_skipped_actions, instance_accessor: false
          class_attribute :_scope_check_skip_jwt_only, instance_accessor: false, default: false
          before_action :authorize_api_key_scope!
        end

        private

        def authorize_api_key_scope!
          # Endpoints explicitly exempt from the scope mechanism (auth, me, public
          # invitation acceptance, per-type-filtered exports, etc.) opt out first,
          # before any key resolution or enforcement. A `jwt_only` skip is the
          # exception: it exempts JWT staff but still enforces scope for secret
          # keys, so it must fall through to key resolution below.
          if scope_check_skipped_for_action? && !self.class._scope_check_skip_jwt_only
            return
          end

          # Fail CLOSED, not open. A nil `current_api_key` legitimately means a
          # non-secret-key request (JWT admin / publishable) authorized by other
          # means, which correctly skips scope checks. But it ALSO happens when
          # this guard runs before authentication resolved the key: a bare
          # `return unless current_api_key` would then skip scope enforcement for
          # an attacker-supplied secret key. So resolve the secret key in place
          # here — never rely on before_action ordering. Only truly non-secret-key
          # requests (nothing to resolve) are waved through.
          resolve_current_api_key_for_scope_check!

          unless current_api_key
            if secret_key_request?
              # A secret-key token was presented but did not resolve to a live key
              # for this store — reject rather than silently skip the scope check.
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:invalid_token],
                message: 'Valid secret API key required',
                status: :unauthorized
              )
            end

            # A `jwt_only` skip exempts the JWT/publishable principal we now know
            # this is (no secret key resolved) — shell data the dashboard reads
            # without a specific scope.
            #
            # Not a delegated credential, though. The exemption exists because
            # a signed-in staff member is already bounded by their role, and an
            # OAuth grant is bounded by something narrower that this would skip
            # — it carries no API key, so it was taking the human's exemption
            # and reading settings its scopes never covered.
            if scope_check_skipped_for_action? && self.class._scope_check_skip_jwt_only
              return if current_oauth_token.blank?

              return authorize_staff_permission!
            end

            # JWT staff pass through the same key gate as secret keys: their
            # roles' catalog keys play the role scopes play for keys, so both
            # principals share one enforcement contract per controller.
            return authorize_staff_permission!
          end

          resource = scoped_resource_name
          # Fail closed: a controller authenticated by API key MUST declare
          # either `scoped_resource :name`, override `scoped_resource_name`,
          # or `skip_scope_check!`.
          raise MissingScopedResource, self.class unless resource

          required = required_permissions(resource).find { |key| !current_api_key.has_scope?(key) }
          return unless required

          render_error(
            code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
            message: "API key lacks scope: #{required}",
            status: :forbidden,
            details: { required_scope: required }
          )
        end

        # The JWT half of the key gate. The staffer's expanded role keys come
        # from Spree::Ability#permission_keys; a custom ability class without
        # that method falls back to plain CanCanCan `authorize!` enforcement.
        def authorize_staff_permission!
          return unless current_user

          resource = scoped_resource_name
          # Fail closed, mirroring the secret-key path: admin controllers must
          # declare their scope (or skip explicitly).
          raise MissingScopedResource, self.class unless resource

          ability = current_ability
          # Scope names outside the catalog (the exports/imports `:all`
          # fallback, host-registered types) defer to CanCanCan's `authorize!`
          # — the caller stays gated per subject, just not by key.
          required = required_permissions(resource).select { |key| Spree.permissions.key?(key) }

          # A custom ability without catalog keys leaves the staffer's own
          # authority to CanCanCan, but a delegated credential is still held
          # to its grant: the person consented to part of their authority, and
          # CanCanCan only ever sees the whole of it.
          unless ability.respond_to?(:permission_keys)
            granted = delegated_permission_keys
            missing = granted && required.find { |key| granted.exclude?(key) }
            return render_missing_permission(missing) if missing

            return
          end

          required = required.find { |key| staff_permission_keys.exclude?(key) }
          return unless required

          Rails.logger.info do
            "[Spree] Access denied: user=#{current_user.id} required=#{required} " \
              "held=#{ability.permission_keys.join(',')}"
          end

          render_missing_permission(required)
        end

        def render_missing_permission(permission)
          render_error(
            code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
            message: "Missing permission: #{permission}",
            status: :forbidden,
            details: { required_permission: permission }
          )
        end

        # Whether the current action opted out of scope checks via
        # `skip_scope_check!` (whole-controller or `only:`). Independent of the
        # `jwt_only` qualifier, which the caller weighs separately.
        def scope_check_skipped_for_action?
          self.class._scope_check_skipped ||
            self.class._scope_check_skipped_actions&.include?(action_name) || false
        end

        # Resolves the request's secret API key into `@current_api_key` if a
        # secret-key token is present and it hasn't been resolved yet, so the scope
        # check does not depend on `authenticate_admin!` having already run. Uses
        # the same memoized lookup as AdminAuthentication (the key selects the
        # request's store — see Admin::StoreContext), and is idempotent: when the
        # key is already loaded (guard runs after auth) it does nothing.
        def resolve_current_api_key_for_scope_check!
          return if @current_api_key
          return unless secret_key_request?

          @current_api_key = secret_api_key
        end

        # The resource name used in scope strings (`read_<name>` / `write_<name>`).
        # Defaults to the class-level `scoped_resource :name` declaration.
        # Override in controllers that resolve scope at request time (e.g. the
        # nested-on-many-parents `CustomFieldsController` returns the parent's
        # route segment).
        def scoped_resource_name
          self.class._scoped_resource
        end

        # The keys this action needs: one for the declared resource, plus one
        # per `also:` resource, each of the same kind.
        def required_permissions(resource)
          [resource, *self.class._also_scoped_resources].map { |name| "#{action_kind}_#{name}" }
        end

        # Maps the action to the scope kind. Consults the controller's
        # `read_actions` (ResourceController's overridable list) when defined,
        # so declaring a custom read-only action once — e.g. `types` — fixes
        # both the CanCanCan action mapping and the required scope kind.
        # Controllers outside the ResourceController hierarchy can still
        # override `action_kind` directly (e.g. dashboard `analytics`).
        def action_kind
          read = respond_to?(:read_actions, true) ? read_actions : READ_ACTIONS
          read.include?(action_name) ? 'read' : 'write'
        end

        # True when authorization derives from the API key's scopes rather
        # than a JWT admin's CanCanCan ability. Mirrors the credential
        # precedence in AdminAuthentication#current_ability (JWT user wins).
        def scope_limited_principal?
          current_api_key.present? && current_user.blank?
        end

        # Whether the caller holds a catalog key beyond the one the action
        # needs — for data another permission guards riding along in a
        # response (an expanded association, an embedded record). Mirrors the
        # key gate's two principals: a secret key carries scopes, a signed-in
        # staffer carries their roles' catalog keys.
        def holds_permission?(key)
          return current_api_key.has_scope?(key) if scope_limited_principal?

          ability = current_ability
          # A custom ability without catalog keys leaves the staffer's own
          # authority to CanCanCan, but a delegated credential still narrows
          # it: the grant is checked on its own, or an OAuth token approved for
          # `read_reports` would pass every member check its owner could.
          unless ability.respond_to?(:permission_keys)
            granted = delegated_permission_keys
            return granted.nil? || granted.include?(key.to_s)
          end

          staff_permission_keys.include?(key.to_s)
        end

        # What a staff principal may do here, as catalog keys.
        #
        # Usually their roles' keys. When the request arrived on a delegated
        # credential — an OAuth token a staff member approved for an agent or
        # an app — the grant's scopes narrow that set: the person consented to
        # part of their authority, not all of it. The grant can only ever
        # subtract, so approving a client never widens what its owner holds.
        #
        # @return [Array<String>]
        def staff_permission_keys
          @staff_permission_keys ||= begin
            ability = current_ability
            held = ability.respond_to?(:permission_keys) ? ability.permission_keys.map(&:to_s) : []
            granted = delegated_permission_keys
            granted.nil? ? held : held & granted
          end
        end

        # The scopes of the delegated credential this request arrived on, or
        # nil when the staff member is acting directly (a dashboard session).
        #
        # Controllers that accept an OAuth token override
        # `current_oauth_token`; everything else inherits nil and is unchanged.
        #
        # @return [Array<String>, nil]
        def delegated_permission_keys
          token = current_oauth_token
          return nil if token.blank?

          Spree.permissions.expand_keys(token.scopes.to_a)
        end

        # The delegated credential this request arrived on.
        #
        # Resolved here rather than overridden per controller: this module is
        # included after the authentication concerns, so an override in one of
        # them loses to this definition and the narrowing silently stops
        # happening — which is how a token scoped to `read_products` once
        # created one.
        #
        # @return [Spree::OauthAccessToken, nil]
        def current_oauth_token
          return nil unless respond_to?(:admin_oauth_token, true)

          admin_oauth_token
        end
      end
    end
  end
end
