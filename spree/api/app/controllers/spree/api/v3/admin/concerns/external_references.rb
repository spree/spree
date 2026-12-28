module Spree
  module Api
    module V3
      module Admin
        module Concerns
          # Lets a connector address records by the identity its own system
          # knows, rather than by Spree's prefixed id.
          #
          # Two halves:
          #
          # * **write** — `external_references` in the payload records the
          #   caller's key for the record it just wrote. Systems the payload
          #   does not mention keep their references, so a PIM sync never
          #   erases the ERP's key.
          # * **read** — a member path may carry `external:<system>:<id>` in
          #   place of the prefixed id, so a connector that only ever learned
          #   the ERP's key can read, update and delete without first asking
          #   Spree for its id.
          #
          # A create carrying an `external_references` entry that already
          # matches a record **updates that record** instead of failing on the
          # unique index — the upsert a nightly feed needs, since a feed cannot
          # know whether Spree has seen a row before.
          #
          # The write hangs off +serialize_resource+ rather than overriding
          # +create+/+update+: several admin controllers implement those
          # themselves (products and orders route through workflows), and every
          # one of them reaches serialization with the saved record. Rendering
          # is the one place they all agree on.
          module ExternalReferences
            extend ActiveSupport::Concern

            # Raised when a payload's external id already names a different
            # record in this store.
            class ConflictingReference < StandardError; end

            # Raised when the system an external id belongs to refuses it,
            # through a validator on Spree.validators.external_references. No
            # other record is in the way, so it is not a conflict.
            class InvalidReference < StandardError; end

            included do
              before_action :update_instead_when_external_id_known, only: :create

              rescue_from ConflictingReference do |error|
                render_error(
                  code: 'conflicting_external_reference',
                  message: error.message,
                  status: :unprocessable_content
                )
              end

              rescue_from InvalidReference do |error|
                render_error(
                  code: 'invalid_external_reference',
                  message: error.message,
                  status: :unprocessable_content
                )
              end
            end

            protected

            # A create whose payload names an external id Spree already knows
            # becomes an update of that record. Without this a re-run of the
            # same feed 422s on the unique index — after persisting a duplicate
            # on controllers whose +create+ builds through a workflow rather
            # than +build_resource+ — which reads to a connector author as "the
            # sync is broken" rather than "already imported".
            #
            # A before_action rather than a +build_resource+ override because
            # products and orders create through workflows and never call
            # +build_resource+; rendering from here halts the action, so every
            # controller's +create+ gets the same upsert.
            #
            # Dispatches into the controller's own +update+, which is the only
            # action that knows how to write that resource (orders update
            # through a service, products through a workflow).
            #
            # A controller whose two actions permit different keys would
            # silently drop a payload key the update action does not name.
            # +normalize_upsert_params!+ is where such a controller reconciles
            # them, and where one prepares state its update path expects; the
            # default is a no-op.
            #
            # This runs before the before_actions a controller declares
            # itself, and rendering here ends the request before they would
            # run. A controller that checks a permission in one of them
            # repeats the check in +authorize_upsert!+.
            def update_instead_when_external_id_known
              existing = find_by_external_reference_params
              return if existing.blank?

              @resource = existing
              authorize_resource!(@resource, :update)
              authorize_parent!(@parent) if @parent.present?
              authorize_upsert!
              return if performed?

              normalize_upsert_params!
              update
            end

            # Refuses an upsert this caller may not make, by rendering or
            # raising, with +@resource+ set to the record it would update.
            # A no-op unless the controller guards its create or update with
            # a before_action of its own.
            def authorize_upsert!; end

            # Rewrites create-shaped keys into the ones this controller's
            # +update+ accepts. A no-op unless the two actions disagree.
            def normalize_upsert_params!; end

            # `external_references` lives in its own table, so it must not
            # reach the model's attribute writer.
            def permitted_params
              super.except(:external_references)
            end

            # Accepts both the `{ system => external_id }` map the serializer
            # renders — so a client can send back exactly what it read — and
            # the `[{ system:, external_id: }]` list a feed finds natural.
            def external_reference_params
              return @external_reference_params if defined?(@external_reference_params)

              raw = params[:external_references]
              raw = raw.to_unsafe_h if raw.respond_to?(:to_unsafe_h)
              @external_reference_params = Spree::ExternalReference.normalize_references(raw)
            end

            # A member path may address the record by an external identity
            # instead of its prefixed id, written `external:<system>:<id>` —
            # e.g. `/admin/products/external:erp:MAT-100`. A connector that
            # only ever learned the ERP's key can then read, update and delete
            # without first querying Spree for its id.
            #
            # It resolves through the controller's own +scope+, so store
            # scoping and authorization are exactly as they are for a prefixed
            # id, and a key belonging to another store is a 404.
            EXTERNAL_ID_PREFIX = 'external:'.freeze

            def find_resource
              return super unless external_id_lookup?

              _prefix, system, external_id = params[:id].split(':', 3)
              scope.with_external_id(system, external_id).take!
            end

            def external_id_lookup?
              params[:id].to_s.start_with?(EXTERNAL_ID_PREFIX) &&
                model_class.respond_to?(:with_external_id) &&
                params[:id].to_s.split(':', 3).length == 3
            end

            def find_by_external_reference_params
              return if external_reference_params.blank?
              return unless model_class.respond_to?(:with_external_id)

              external_reference_params.each do |entry|
                match = scope.with_external_id(entry[:system], entry[:external_id]).take
                return match if match.present?
              end

              nil
            end

            def serialize_resource(resource, **options)
              write_external_references(resource)
              super
            end

            def write_external_references(resource)
              # Cheapest guard first: a GET must not even parse the params.
              return unless request.post? || request.patch? || request.put?
              return if external_reference_params.blank?
              return unless resource.respond_to?(:assign_external_references)
              return unless resource.persisted?

              # No reload needed: set_external_id resets the association, so
              # the serializer's read fetches the fresh rows.
              resource.assign_external_references(external_reference_params)
            rescue ActiveRecord::RecordInvalid => e
              message = e.record.errors.full_messages.to_sentence

              # The key already names a different record in this store. The
              # resource itself is written by now, so this reports what could
              # not be recorded rather than pretending the write failed.
              raise Spree::Api::V3::Admin::Concerns::ExternalReferences::ConflictingReference, message if taken_reference?(e.record)

              # Anything else is the reference itself refused, such as by a
              # registered validator, on whichever attribute it names.
              raise Spree::Api::V3::Admin::Concerns::ExternalReferences::InvalidReference, message
            end

            def taken_reference?(reference)
              reference.errors.details.values_at(:external_id, :resource_id).flatten.compact.any? { |detail| detail[:error] == :taken }
            end
          end
        end
      end
    end
  end
end
