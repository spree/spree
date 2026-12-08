module Spree
  module Api
    module V3
      module Admin
        class ApiKeysController < ResourceController
          include Spree::Api::V3::Admin::RoleGrantGuard

          # Dedicated scope — key management is credential-administration, not
          # store configuration. A `write_settings` key must not be able to
          # revoke or destroy higher-privileged keys.
          scoped_resource :api_keys

          # Introspecting the credential you authenticated with never requires
          # `read_api_keys` — any key can describe itself.
          skip_scope_check! only: :current

          # `key_type`, `scopes` and `channel_id` are create-only (immutability
          # lives on Spree::ApiKey), so a rename returns 200 rather than 422.
          request_params :api_key do |body|
            body.attribute :name, :string, required: true
            body.attribute :key_type, :string, required: true, only: :create, choices: Spree::ApiKey::KEY_TYPES
            body.attribute :scopes, :array, of: :string,
              only: :create,
              example: %w[read_orders write_products],
              description: 'Required for secret keys. You can only grant scopes you hold yourself. Fixed once created: to change them, create a new key and revoke the old one.'
            body.attribute :channel_id, :id,
              only: :create,
              description: 'Binds a publishable key to one channel of the store (`ch_...`), so it rejects requests for other channels. Fixed once created; omit it for a store-wide key.'
            body.attribute :server_side, :boolean,
                           description: 'Ignored on secret keys. Marks a key kept on a server, such as a server-rendered storefront, ' \
                                        'which may then send each shopper\'s IP address in the `X-Spree-Buyer-IP` header so rate ' \
                                        'limits count shoppers separately. Defaults to `true` for a new publishable key. Set it to ' \
                                        '`false` for a key shipped to a browser or app: anyone holding a server-side key can choose ' \
                                        'the address they are counted under. Only a signed-in staff member can turn it on: a request ' \
                                        'made with an API key gets a 403 for it, and the publishable keys it creates default to ' \
                                        '`false`. Turning it on emails every store admin.'
          end

          # POST /api/v3/admin/api_keys
          # Prevents scope amplification for BOTH principals: a key minted via a
          # secret API key can only carry scopes that key already holds, and a
          # JWT staffer can only mint scopes within their own roles' permission
          # keys (admin-role holders are unbounded). Scopes and role permissions
          # share the catalog vocabulary, so both compare as expanded key sets.
          def create
            return render_server_side_denied if server_side_requested_by_api_key?

            if scope_limited_principal?
              excess = requested_scopes.reject { |s| current_api_key.has_scope?(s) }
            else
              excess = excess_permission_keys(requested_scopes)
            end

            if excess.any?
              return render_error(
                code: ERROR_CODES[:access_denied],
                message: "Cannot grant scopes beyond your own: #{excess.join(', ')}",
                status: :forbidden,
                details: { excess_scopes: excess }
              )
            end

            super
          end

          def update
            return render_server_side_denied if server_side_requested_by_api_key?

            @resource.changed_by = current_actor
            super
          end

          # PATCH /api/v3/admin/api_keys/:id/revoke
          # Marks the key revoked rather than deleting it — the row stays so
          # audit logs and `created_by`/`revoked_by` remain queryable. Hard
          # deletion is available via `destroy` for cleanup.
          def revoke
            @resource = find_resource
            authorize!(:update, @resource)

            @resource.revoke!(current_actor)
            render json: serialize_resource(@resource)
          end

          # GET /api/v3/admin/api_keys/current
          # Describes the key that authenticated this request, including its
          # live scopes — so a client (e.g. the `spree api` CLI) can show the
          # real, current authority instead of a stale local snapshot. Only
          # secret-key principals have a single key; a JWT admin does not.
          #
          # This is the secret-key half of "describe the current credential";
          # the JWT-admin half is GET /api/v3/admin/me (see MeController), which
          # returns the user + their CanCanCan permissions.
          def current
            unless current_api_key
              return render_error(
                code: ERROR_CODES[:record_not_found],
                message: I18n.t('spree.api_key_no_current_key'),
                status: :not_found
              )
            end

            key = serialize_resource(current_api_key)
            # Any key may describe itself, but where its creator was is api_keys data.
            # Blanked rather than dropped, since the ApiKey schema requires the field.
            key = key.merge('created_by_ip_address' => nil) unless current_api_key.has_scope?('read_api_keys')
            render json: key
          end

          protected

          def model_class
            Spree::ApiKey
          end

          def serializer_class
            Spree.api.admin_api_key_serializer
          end

          def scope
            current_store.api_keys.accessible_by(current_ability, :show)
          end

          # Stamp the creating user; key generation (token, prefix, digest)
          # happens in `before_validation :generate_token` on the model.
          def build_resource
            scope.new(permitted_params).tap do |key|
              key.created_by = current_actor
              key.created_by_ip_address = request.remote_ip
            end
          end

          # No extension union: an API key's scopes and type are the authorization
          # surface itself, not extensible resource data.
          def permitted_params
            permitted = params.permit(*declared_permitted_attributes)
            return permitted unless scope_limited_principal? && action_name == 'create'

            permitted.with_defaults(server_side: false)
          end

          private

          # An API key can mint publishable keys without limit, and each
          # server-side one gets its own key-wide sign-in cap, so only a
          # signed-in staff member may turn it on.
          def server_side_requested_by_api_key?
            return false unless scope_limited_principal? && ActiveModel::Type::Boolean.new.cast(params[:server_side])

            @resource ? @resource.publishable? && !@resource.server_side? : params[:key_type].to_s == 'publishable'
          end

          def render_server_side_denied
            render_error(
              code: ERROR_CODES[:access_denied],
              message: I18n.t('spree.api.api_key_server_side_staff_only'),
              status: :forbidden
            )
          end

          def requested_scopes
            Array(params[:scopes]).map(&:to_s).reject(&:blank?)
          end
        end
      end
    end
  end
end
