module Spree
  module Api
    module V3
      module Admin
        # The store's storefront (Spree::Api::Storefront): the address
        # customers shop at, whether the storefront clears its cache when the
        # catalog changes, and what the storefront asks of shoppers.
        class StorefrontController < Admin::BaseController
          include Spree::Api::V3::Admin::RoleGrantGuard
          include WebhookSubscriptionGuard

          scoped_resource :settings

          before_action :require_sync_on!, only: [:check, :renew_key]

          request_params 'StorefrontUpdateParams', action: :update do |body|
            body.attribute :storefront_url, :string,
                           example: 'https://shop.example.com',
                           description: 'The address customers shop at. Only its scheme, host and port are kept; ' \
                                        '`https` is assumed without a scheme.'
            body.include_attributes Spree::Api::V3::Admin::StorefrontSettingsRequestSchema
          end

          request_params 'StorefrontRenewKeyParams', action: :renew_key do |body|
            body.attribute :key_id, :string,
                           required: true,
                           example: '9f86d081884c7d65',
                           description: 'The `key_id` of the key to replace, so a key renewed meanwhile is not replaced again.'
          end

          # GET /api/v3/admin/storefront
          def show
            authorize! :show, current_store

            render_storefront
          end

          # PATCH /api/v3/admin/storefront
          #
          # Saves the storefront URL, allows it to call the Store API, and
          # turns storefront sync on for it. Settings sent without a URL are
          # only saved.
          def update
            authorize! :update, current_store

            settings = params.permit(*declared_permitted_attributes).except(:storefront_url)
            current_store.assign_attributes(settings)
            if settings.present? && !params.key?(:storefront_url)
              current_store.save!
              return render_storefront
            end

            # An empty request turns sync on at the URL saved now.
            connect_storefront if params.key?(:storefront_url) || storefront.storefront_url.nil?
            return if performed?

            sync_error = turn_on_sync
            check_storefront if sync_error.nil?
            render_storefront(sync_error: sync_error)
          end

          # POST /api/v3/admin/storefront/check
          def check
            storefront.check!
            render_storefront
          end

          # POST /api/v3/admin/storefront/renew_key
          def renew_key
            # Locked, so the endpoint cannot be switched off or changed between
            # the check and the new key.
            storefront.endpoint.with_lock do
              require_sync_on!
              next if performed?
              next render_key_changed unless storefront.key_id == params[:key_id]

              missing = missing_event_permissions(storefront.endpoint.subscriptions)
              missing.any? ? render_missing_event_permissions(missing) : storefront.renew_key!
            end
            return if performed?

            check_storefront
            render_storefront
          end

          private

          def connect_storefront
            origin = Spree::AllowedOrigin.normalize_origin(params[:storefront_url])
            if origin.nil?
              return render_error(code: ERROR_CODES[:parameter_invalid], message: 'storefront_url must be an http or https address',
                                  status: :unprocessable_content)
            end

            # A page on an allowed origin receives the session of any admin who
            # opens it, so adding one takes the authority of an admin
            # (see AllowedOriginsController).
            return if storefront.connect!(origin, allow_new_origin: caller_holds_admin_role?)

            render_error(code: ERROR_CODES[:access_denied], message: 'Only a store admin can connect a storefront at a new address',
                         status: :forbidden)
          end

          def storefront
            @storefront ||= Spree::Api::Storefront.new(current_store)
          end

          # The storefront URL stays saved when sync cannot be turned on: a
          # storefront at a private address, or a caller who may not route
          # events to it, still gets connected.
          #
          # @return [String, nil] why sync could not be turned on
          def turn_on_sync
            return 'Storefront sync requires the write_webhooks permission' unless manages_webhooks?

            # Locked from check to save, so another caller's change to the
            # endpoint cannot land in between.
            locking_endpoint do
              moving = storefront.endpoint unless storefront.endpoint&.url == storefront.webhook_url
              missing = storefront.sync_on? ? [] : missing_event_permissions(storefront.subscriptions, repointing: moving)
              next missing_event_permissions_message(missing) if missing.any?

              storefront.turn_on_sync!
              nil
            end
          rescue ActiveRecord::RecordInvalid => e
            message = e.record.errors.full_messages.to_sentence
            # Drops the refused URL, so the status is the saved endpoint's.
            storefront.endpoint&.reload
            message
          end

          def locking_endpoint(&)
            storefront.endpoint ? storefront.endpoint.with_lock(&) : yield
          end

          # The key is shown only in this answer, so a test that cannot be sent
          # must not lose it.
          def check_storefront
            storefront.check!
          rescue StandardError => e
            Rails.error.report(e, context: { store_id: current_store.id }, source: 'spree.api')
          end

          def render_storefront(sync_error: nil)
            render json: Spree.api.admin_storefront_serializer.new(storefront, params: { sync_error: sync_error }).to_h
          end

          def manages_webhooks?
            holds_permission?('write_webhooks') &&
              (storefront.endpoint ? can?(:update, storefront.endpoint) : can?(:create, Spree::WebhookEndpoint))
          end

          def render_key_changed
            render_error(
              code: ERROR_CODES[:storefront_key_changed],
              message: 'The storefront sync key has changed. Read the storefront again before renewing it.',
              status: :unprocessable_content
            )
          end

          def require_sync_on!
            raise CanCan::AccessDenied unless manages_webhooks?
            return if storefront.sync_on?

            render_error(
              code: ERROR_CODES[:storefront_sync_off],
              message: 'Storefront sync is off. Save the storefront URL to turn it on.',
              status: :unprocessable_content
            )
          end
        end
      end
    end
  end
end
