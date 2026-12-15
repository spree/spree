module Spree
  module Api
    module V3
      module Admin
        # See `docs/plans/5.6-admin-spa-csv-import.md`.
        #
        # There is no standalone imports scope: an import is a bulk write of
        # the records it creates, so every action — including reads, which
        # expose the uploaded data — maps to the write scope of the imported
        # resource (Spree::Imports::Customers => `write_customers`; see
        # Spree::Import.required_scope). The index is filtered to the types
        # the key can write.
        class ImportsController < ResourceController
          include ActiveStorage::SetCurrent

          # The index spans many import types — `scope` filters it to the
          # writable ones instead of gating on a single scope.
          skip_scope_check! only: :index

          # What an import takes on create and can still change while it is in `mapping`.
          IMPORT_SETTINGS = lambda do |body|
            body.attribute :preset, :string,
                           nullable: true,
                           example: 'shopify',
                           description: 'The platform export the file came from, from `GET /imports/presets`. ' \
                                        "Left out on create, it is detected from the file's headers. " \
                                        'Changing it while the import is in `mapping` guesses the column mapping again; ' \
                                        'an empty value clears it.'
            body.attribute :options, :hash,
                           example: { currency: 'EUR' },
                           description: 'Values the file cannot carry, such as the currency of a products file, by option name. ' \
                                        'The options an import takes are in its `available_options`.'
            body.attribute :skip_events, :boolean,
                           description: 'When true, the records the import writes publish no events, ' \
                                        'so no webhooks fire and no integration syncs them. ' \
                                        'Starts true for an import with a preset (a migration), false otherwise.'
            body.attribute :update_existing, :boolean,
                           description: 'When false, a row matching a record that already exists is skipped instead of updating it. Defaults to true.'
          end

          request_params :import do |body|
            body.attribute :type, :string,
              required: true, on: :create,
              example: 'products',
              description: 'Which dataset to import, as its shorthand: `products`, `customers`, `product_translations`, `price_list_prices`, `purchase_orders`, or a type an extension registers.'
            body.attribute :attachment_signed_id, :string,
              required: true, on: :create,
              description: 'The `signed_id` of the uploaded CSV, from `files.upload()` with `visibility: "private"`.'
            body.attribute :delimiter, :string,
              choices: [',', ';', '|', "\t"],
              example: ',',
              description: 'CSV column separator. Defaults to a comma.'
            IMPORT_SETTINGS.call(body)
            body.attribute :results_url, :string,
              example: 'https://admin.example.com/store_abc/settings/imports',
              description: "Absolute URL of your admin imports view; the import-done email links back to it with `?import=<id>` appended. Only honored when it matches one of the store's allowed origins."
            body.attribute :price_list_id, :id,
              description: 'For `price_list_prices` imports: the price list the rows are merged into. Must belong to the current store; other types ignore it.'
          end

          request_params 'ImportUpdateParams', action: :update do |body|
            IMPORT_SETTINGS.call(body)
            body.attribute :mappings, :array,
                           description: 'Column assignments to save without starting the import. The file scan runs again with them.' do |mapping|
              mapping.attribute :schema_field, :string,
                                required: true, example: 'slug', description: "A schema field name from the import's `schema_fields`."
              mapping.attribute :file_column, :string,
                                nullable: true, example: 'Product Handle',
                                description: 'The CSV header to read the field from; null unmaps the field.'
            end
          end

          request_params 'ImportCompleteMappingParams', action: :complete_mapping do |body|
            body.attribute :mappings, :array,
              description: 'Column assignments to apply before processing starts. Omit to accept the ones assigned on create.' do |mapping|
              mapping.attribute :schema_field, :string,
                required: true,
                example: 'slug',
                description: "A schema field name from the import's `schema_fields`."
              mapping.attribute :file_column, :string,
                nullable: true,
                example: 'Product Handle',
                description: 'The CSV header to read the field from; null unmaps the field.'
            end
          end

          # POST /api/v3/admin/imports
          #
          # `attachment_signed_id` is a signed id obtained from
          # POST /api/v3/admin/files. On success the import advances
          # straight into `mapping` (auto-assigning file columns from the CSV
          # headers), so the response already carries the mapping payload.
          def create
            @resource = build_resource
            authorize_resource!(@resource, :create)
            # After authorization: a 404 for an unknown list must not tell a
            # caller without import rights whether the id exists.
            assign_price_list(@resource)

            if @resource.save
              begin
                result = Spree.import_start_mapping_workflow.call(import: @resource)

                return render_service_error(result.error) unless result.success?
              rescue ::CSV::MalformedCSVError, EncodingError => e
                @resource.update_columns(status: 'failed', processing_errors: e.message, updated_at: Time.current)
                return render_error(
                  code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                  message: "Could not parse CSV: #{e.message}",
                  status: :unprocessable_content
                )
              end

              render json: serialize_resource(@resource), status: :created
            else
              render_errors(@resource.errors)
            end
          end

          # PATCH /api/v3/admin/imports/:id
          #
          # Changes an import in `mapping`: its preset, options, switches and
          # column mapping, without starting it. 422 in any other status.
          def update
            @resource = find_resource
            authorize_resource!(@resource, :update)

            return if refuse_seller_owned!

            result = Spree.import_update_mapping_workflow.call(import: @resource, attributes: permitted_params.to_h)
            return render_service_error(result.error) unless result.success?

            render json: serialize_resource(@resource.reload)
          end

          # GET /api/v3/admin/imports/presets?type=products
          #
          # The platform exports an import type recognises, with the options
          # each one asks for.
          def presets
            klass = resolve_import_type(params[:type])

            unless klass
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: 'Unknown import type',
                status: :unprocessable_content
              )
            end

            import = klass.new(store: current_store)
            authorize_resource!(import, :create)
            presets = Spree::ImportPreset.for_type(klass).map do |preset|
              import.preferred_preset = preset.key
              { key: preset.key, label: preset.label, options: import.option_descriptions }
            end

            render json: { data: presets }
          end

          # PATCH /api/v3/admin/imports/:id/complete_mapping
          #
          # Applies the submitted mappings atomically, then transitions out of
          # mapping (which enqueues row creation + processing). 422 when
          # required schema fields remain unmapped or a file column is
          # assigned twice.
          def complete_mapping
            @resource = find_resource
            authorize_resource!(@resource, :update)

            unless @resource.mapping?
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: 'Import is not in the mapping state',
                status: :unprocessable_content
              )
            end

            applied = apply_mappings(@resource)
            return render_service_error(applied.error) if applied&.failure?

            if @resource.mapping_done?
              result = Spree.import_complete_mapping_workflow.call(import: @resource)

              return render_service_error(result.error) unless result.success?

              render json: serialize_resource(@resource)
            else
              missing = @resource.required_fields - @resource.mappings.mapped.pluck(:schema_field)
              # Every required field is mapped, so what is missing is an option.
              if missing.empty?
                return render_error(
                  code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                  message: I18n.t('spree.import_options_missing'),
                  status: :unprocessable_content,
                  details: { missing_options: @resource.missing_options }
                )
              end

              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: "Required fields are not mapped: #{missing.join(', ')}",
                status: :unprocessable_content,
                details: { missing_required_fields: missing }
              )
            end
          rescue ActiveRecord::RecordInvalid => e
            render_validation_error(e.record.errors)
          end

          # PATCH /api/v3/admin/imports/:id/retry_failed_rows
          #
          # Re-dispatches processing over the rows still `failed` (the
          # dispatcher's pending_and_failed scope picks them up). 422 unless
          # the import is `completed` with failures.
          def retry_failed_rows
            @resource = find_resource
            authorize_resource!(@resource, :update)

            return if refuse_seller_owned!

            result = Spree.import_retry_failed_rows_workflow.call(import: @resource)

            if result.success?
              render json: serialize_resource(@resource)
            else
              render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: 'Import has no failed rows to retry',
                status: :unprocessable_content
              )
            end
          end

          # GET /api/v3/admin/imports/:id/download
          #
          # Streams the originally uploaded CSV — the audit trail for what
          # was actually imported. Same inline-streaming rationale as
          # ExportsController#download: a signed ActiveStorage URL neither
          # survives the SPA's `/api/*`-only dev proxy nor carries the JWT.
          def download
            @resource = find_resource
            authorize_resource!(@resource, :show)

            attachment = @resource.attachment
            unless attachment.attached?
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: 'Import has no attached file',
                status: :unprocessable_content
              )
            end

            send_data(
              attachment.download,
              filename: attachment.filename.to_s,
              type: attachment.content_type || 'text/csv',
              disposition: 'attachment'
            )
          end

          # GET /api/v3/admin/imports/template?type=Spree::Imports::Products
          #
          # CSV header row for the type's schema (including the custom_field
          # columns available for the model) — the "Download template" link
          # in the admin dashboard.
          def template
            klass = resolve_import_type(params[:type])

            unless klass
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
                message: 'Unknown import type',
                status: :unprocessable_content
              )
            end

            import = klass.new
            send_data import.template_csv,
                      filename: import.template_csv_filename,
                      type: 'text/csv',
                      disposition: 'attachment'
          end

          # GET /api/v3/admin/imports/example?type=products
          #
          # Redirects to the populated example CSV for the type — the counterpart
          # to `template` above. 404s for a type that ships no example file.
          #
          # The client can't build this URL itself: it is pinned to the
          # installed Spree version, and exposing that version over the API
          # would fingerprint the deployment for anyone matching CVEs. Resolving
          # it here keeps the version server-side.
          def example
            klass = resolve_import_type(params[:type])
            url = klass&.sample_csv_url

            unless url
              return render_error(
                code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:record_not_found],
                message: 'No example CSV for this import type',
                status: :not_found
              )
            end

            redirect_to url, allow_other_host: true, status: :found
          end

          # DELETE /api/v3/admin/imports/:id
          #
          # An operator deletes their own imports. A seller's is theirs to
          # remove — see `refuse_seller_owned!`.
          def destroy
            @resource = find_resource
            authorize_resource!(@resource, :destroy)

            return if refuse_seller_owned!

            super
          end

          protected

          def model_class
            Spree::Import
          end

          def serializer_class
            Spree.api.admin_import_serializer
          end

          def scope_includes
            [:user, :mappings, { attachment_attachment: :blob }]
          end

          # Narrowed to the kinds this caller may write.
          #
          # Filtered for every principal that carries a ceiling, not only a
          # secret key — see the matching note on Admin::ExportsController.
          # It matters more here: an import row carries `sample_row`, a real
          # line from the uploaded file, so an unfiltered list handed a
          # read-only agent live customer data rather than only metadata.
          def scope
            collection = super
            collection.where(type: writable_import_types)
          end

          # Loaded by both the scope gate (before_action) and the member
          # actions — memoize so the record is fetched once.
          def find_resource
            @find_resource ||= super
          end

          # Every action on an import maps to the write scope of the imported
          # resource: creating is a bulk write, and status/rows expose the
          # uploaded data, so read-only keys get nothing.
          def action_kind
            'write'
          end

          # Unresolvable types (blank/unknown `type` on create/template) fall
          # back to `:all`, so only `write_all` keys reach the model's own
          # validation.
          def scoped_resource_name
            import_class&.required_scope || :all
          end

          def build_resource
            klass = resolve_import_type(permitted_params[:type]) || Spree::Import
            attrs = permitted_params.except(:type, :price_list_id).merge(
              store: current_store,
              user: acting_admin_user
            )
            # The done email links back to results_url — allowed origins only.
            attrs[:results_url] = validated_allowed_origin_url(attrs[:results_url])
            klass.new(attrs)
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          # A price-list import writes into one list, named by its prefixed id.
          # Resolved through the current store, so another store's list is a
          # 404 rather than a write into it; a type without a list ignores the
          # parameter. `permitted_params` does not normalize, so the raw
          # prefixed id is what arrives here.
          def assign_price_list(import)
            return unless import.respond_to?(:price_list=)

            prefixed_id = permitted_params[:price_list_id]
            return if prefixed_id.blank?

            import.price_list = current_store.price_lists.find_by_prefix_id!(prefixed_id)
          end

          # Returns the registered Import subclass matching `name`, or nil.
          #
          # Takes the API shorthand (`"products"`), the same value the
          # serializer emits. The fully-qualified class name is also accepted so
          # a `type` read back from the API round-trips either way.
          #
          # The class comes from `available_types` (a trusted in-process
          # registry), not from the request — `name` is only used to *select* an
          # entry in the allowlist (same pattern as
          # ExportsController#resolve_export_type).
          def resolve_import_type(name)
            return nil if name.blank?

            name = name.to_s
            Spree::Import.available_types.find { |type| type.api_type == name }
          end

          private

          # Refuses a write against an import one of this store's sellers ran,
          # rendering 422 and answering true so the caller returns.
          #
          # An operator can see every import in their marketplace — that is the
          # point of the store-scoped list, and it is what makes a seller's
          # failed rows debuggable. Acting on one is different: a retry re-runs
          # writes into the seller's own catalog, and nothing on the import
          # would record that the operator, rather than the seller, caused
          # them. So reads span the store and writes stay with whoever owns the
          # row.
          #
          # @return [Boolean]
          def refuse_seller_owned!
            return false if @resource.seller_id.blank?

            render_error(
              code: Spree::Api::V3::ErrorHandler::ERROR_CODES[:validation_error],
              message: I18n.t('spree.api.cannot_modify_seller_import'),
              status: :unprocessable_content
            )
            true
          end

          # Imports require a user: row processors resolve records through
          # `import.current_ability`. JWT requests use the signed-in admin;
          # API-key requests attribute to the key's creator when that is an
          # admin user, otherwise the model's presence validation renders 422.
          def acting_admin_user
            return try_spree_current_user if try_spree_current_user

            created_by = current_api_key&.created_by
            created_by if created_by.is_a?(Spree.admin_user_class)
          end

          def import_class
            case action_name
            when 'create', 'template', 'example', 'presets' then resolve_import_type(params[:type])
            else find_resource.class
            end
          end

          # `write_all` is not a catalog key, so it is asked of a secret key
          # directly; every shipped import declares a required scope.
          def writable_import_types
            Spree::Import.available_types.select do |type|
              required = type.required_scope
              next current_api_key&.has_scope?('write_all') if required.blank?

              holds_permission?("write_#{required}")
            end.map(&:to_s)
          end

          # Through the mapping workflow, which also scans the file again for
          # a mapping that cannot start yet.
          def apply_mappings(import)
            submitted = params[:mappings]
            return if submitted.blank?

            entries = submitted.map { |entry| entry.permit(:schema_field, :file_column).to_h }
            Spree.import_update_mapping_workflow.call(import: import, attributes: { mappings: entries })
          end
        end
      end
    end
  end
end
