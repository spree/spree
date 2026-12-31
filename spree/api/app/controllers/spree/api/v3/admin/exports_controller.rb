module Spree
  module Api
    module V3
      module Admin
        # See `docs/plans/5.5-admin-spa-csv-export.md`.
        #
        # There is no standalone exports scope: an export is a bulk read of
        # the records it contains, so each export type is gated by the read
        # scope of the exported resource (Spree::Exports::Customers =>
        # `read_customers`; see Spree::Export.required_scope), and the index
        # is filtered to the types the key can read.
        class ExportsController < ResourceController
          include ActiveStorage::SetCurrent

          # The index spans many export types — `scope` filters it to the
          # readable ones instead of gating on a single scope.
          skip_scope_check! only: :index

          request_params :export do |body|
            body.attribute :type, :string,
                           required: true, on: :create,
                           example: 'products',
                           description: 'Which dataset to export, as its shorthand: `products`, `orders`, `customers`, ' \
                                        '`product_translations`, `gift_cards`, `coupon_codes`, `newsletter_subscribers`, ' \
                                        '`price_list_prices`, `purchase_orders`, `invoices`, `carts`, or a type an extension registers.'
            body.attribute :record_selection, :string,
              choices: %w[filtered all],
              example: 'filtered',
              description: '`filtered` (the default) keeps `search_params`; `all` ignores them and exports every record in scope.'
            body.attribute :results_url, :string,
                           example: 'https://admin.example.com/store_abc/exports',
                           description: 'Absolute URL of the page the export-done email links to, with `?export=<id>` appended. Only ' \
                                        "honored when it matches one of the store's allowed origins; otherwise the email links to the " \
                                        'dashboard, which downloads the file.'
            # Read from the raw params: a Ransack hash nests groupings, which
            # `permit(search_params: {})` rejects.
            body.attribute :search_params, :hash,
              permit: false,
              example: { name_cont: 'shirt' },
              description: 'A Ransack query, with the predicates the list endpoint accepts. A `price_list_prices` export requires `price_list_id_eq` naming a price list of the current store, and refuses `record_selection: "all"`.'
          end

          # We stream the CSV inline rather than redirecting to ActiveStorage's
          # signed-URL endpoint because the SPA's Vite proxy only forwards
          # `/api/*`. A cross-origin redirect to `/rails/active_storage/...`
          # strips the Authorization header and the download fails silently.
          # POST /api/v3/admin/exports
          def create
            @resource = build_resource
            authorize_resource!(@resource, :create)
            return if render_missing_member_scopes(@resource)
            return if render_filter_beyond_permissions(@resource)

            save_and_render(@resource, status: :created)
          end

          def download
            @resource = find_resource
            authorize_resource!(@resource, :show)
            return if render_missing_member_scopes(@resource)

            unless @resource.done?
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:export_not_ready],
                message: 'Export is not ready yet',
                status: :unprocessable_content
              )
            end

            attachment = @resource.attachment
            send_data(
              attachment.download,
              filename: attachment.filename.to_s,
              type: attachment.content_type || 'text/csv',
              disposition: 'attachment'
            )
          end

          protected

          def model_class
            Spree::Export
          end

          # The file is shared across the store, so a reader needs whatever
          # its contents demanded of the creator, not only the type's scope.
          def authorize_resource!(resource = @resource, action = action_name.to_sym)
            super
            permission = resource.try(:additional_read_permission)
            raise CanCan::AccessDenied if permission && !holds_permission?(permission)
          end

          def serializer_class
            Spree.api.admin_export_serializer
          end

          def scope_includes
            [:user, { attachment_attachment: :blob }]
          end

          # Narrowed to the kinds this caller may read.
          #
          # Filtered for every principal that carries a ceiling, not only a
          # secret key: an OAuth token resolves as a staff user with no key,
          # so testing for one let an agent list every export in the store —
          # including that customer and gift-card exports exist — whatever the
          # merchant consented to. A staff member on a narrow role was
          # unfiltered for the same reason.
          def scope
            collection = super
            collection.where(type: readable_export_types)
          end

          # Loaded by both the scope gate (before_action) and the member
          # actions — memoize so the record is fetched once.
          def find_resource
            @find_resource ||= super
          end

          # Exports never mutate commerce data; creating or downloading one
          # is a bulk read, so those map to the read-level scope. Deleting the
          # file takes it away from everyone else who may read it, so that
          # is a write.
          def action_kind
            action_name == 'destroy' ? 'write' : 'read'
          end

          # Unresolvable types (blank/unknown `type` on create) fall back to
          # `:all`, so only `read_all`/`write_all` keys reach the model's own
          # validation.
          def scoped_resource_name
            export_class&.required_scope || :all
          end

          def build_resource
            klass = resolve_export_type(permitted_params[:type]) || Spree::Export
            attrs = permitted_params.except(:type).merge(
              store: current_store,
              user: try_spree_current_user
            )
            # The done email's download button target — allowed origins only.
            attrs[:results_url] = validated_allowed_origin_url(attrs[:results_url])
            klass.new(attrs)
          end

          # `:format` is intentionally dropped — only CSV is supported and Rails'
          # request format would otherwise overwrite the model's enum.
          def permitted_params
            attrs = params.permit(*permitted_attributes)
            raw = params[:search_params]
            attrs[:search_params] = raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw if raw.present?
            attrs
          end

          # Returns the registered Export subclass matching `name`, or nil.
          #
          # Takes the API shorthand (`"products"`), the same value the
          # serializer emits. The fully-qualified class name is also accepted so
          # a `type` read back from the API round-trips either way.
          #
          # The class comes from `available_types` (a trusted in-process
          # registry), not from the request — `name` is only used to *select* an
          # entry in the allowlist, which also keeps the data flow legible to
          # static analyzers (no `constantize` on user input at all).
          def resolve_export_type(name)
            return nil if name.blank?

            name = name.to_s
            Spree::Export.available_types.find { |type| type.api_type == name }
          end

          private

          # A report export reads whatever its query groups or filters by, so
          # it is held to the per-member scopes the reporting endpoint checks
          # (customers, products, promotions…), not just `read_reports`. The
          # export model checks the requesting user's ability; an OAuth grant
          # authenticates as the staff member who approved it, so without
          # this a grant for `read_reports` alone could export, or download,
          # a report broken down by customer — names, emails and spend.
          #
          # @return [Boolean] whether the request was refused
          def render_missing_member_scopes(export)
            required = export.required_key_scopes

            if required.nil?
              # A new export's query that does not compile is the model's to
              # refuse, with a validation error naming the problem. A stored
              # one whose members can no longer be resolved fails closed:
              # what it reads cannot be checked against this credential.
              return false if export.new_record?

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
                message: 'This report export can no longer be checked against your permissions',
                status: :forbidden
              )
              return true
            end

            missing = required.reject { |scope| holds_permission?(scope) }
            return false if missing.empty?

            render_error(
              code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
              message: "Missing permission: #{missing.join(', ')}",
              status: :forbidden,
              details: { required_scopes: missing }
            )
            true
          end

          # An export runs later, without its caller. A condition the caller's
          # own list would ignore (see Admin::EmbedPermissions) would decide
          # which rows land in the file, so the export is refused instead. An
          # export of every record drops its filter, so it has none to check.
          #
          # @return [Boolean] whether the request was refused
          def render_filter_beyond_permissions(export)
            return false if export.record_selection == 'all' || export.seller_id.present? || !export.valid?
            return false unless export.filter_beyond?(filter_audience(export.model_class))

            render_error(
              code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:access_denied],
              message: 'The filter reaches records your permissions do not cover',
              status: :forbidden
            )
            true
          end

          def export_class
            action_name == 'create' ? resolve_export_type(params[:type]) : find_resource.class
          end

          # `read_all` is not a catalog key, so it is asked of a secret key
          # directly; every shipped export declares a required scope, and an
          # extension type that declares none is readable only by a key that
          # holds everything.
          def readable_export_types
            Spree::Export.available_types.select do |type|
              required = type.required_scope
              next current_api_key&.has_scope?('read_all') if required.blank?

              holds_permission?("read_#{required}")
            end.map(&:to_s)
          end
        end
      end
    end
  end
end
