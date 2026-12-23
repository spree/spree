module Spree
  module Api
    module V3
      module Admin
        # Product feeds: the store's catalog as files a shopping service
        # reads, generated in the background (docs/plans/6.2-product-feeds.md).
        class DataFeedsController < ResourceController
          include Spree::Api::V3::Admin::SubclassedResource

          scoped_resource :settings

          subclassed_via -> { Spree::DataFeed.available_types },
                         unknown_type_error: 'unknown_data_feed_type'

          request_params :data_feed do |body|
            body.attribute :type, :string,
                           required: true, only: :create, example: 'google',
                           description: 'A type from the data feed types endpoint. A store has one feed of each type.'
            body.attribute :name, :string, required: true, on: :create, example: 'Google Shopping'
            body.attribute :slug, :string,
                           example: 'google-shopping',
                           description: "The last part of the feed's storefront address. " \
                                        'A new feed without one gets a random one; an update without one keeps the current one. ' \
                                        'Changing it changes the address a shopping service must be given.'
            body.attribute :market_id, :id,
                           description: 'The market an `openai` feed covers. ' \
                                        'A new feed without one takes the market that sells to the United States, or else the default market. ' \
                                        "Changing it changes the feed's address. A `google` feed covers every market and takes none."
            body.attribute :active, :boolean,
                           description: 'A new feed is active unless this is false. ' \
                                        'Turning a feed off deletes its files; turning it on generates them again.'
          end

          # GET /api/v3/admin/data_feeds/types
          def types
            authorize! :read, model_class

            render json: { data: serialize_types(model_class.types_listing, Spree.api.admin_data_feed_type_serializer) }
          end

          # POST /api/v3/admin/data_feeds/:id/regenerate
          #
          # Queues a run. The files keep serving their last version meanwhile.
          def regenerate
            @resource = find_resource
            authorize_resource!(@resource, :update)

            unless @resource.active?
              return render_error(code: 'data_feed_inactive', message: I18n.t('spree.api.errors.data_feed_inactive'), status: :unprocessable_content)
            end

            # False when the queue refuses the job.
            unless @resource.generate_later
              return render_error(
                code: 'data_feed_not_queued', message: I18n.t('spree.api.errors.data_feed_not_queued'), status: :service_unavailable
              )
            end

            render json: serialize_resource(@resource), status: :accepted
          end

          protected

          def model_class
            Spree::DataFeed
          end

          def serializer_class
            Spree.api.admin_data_feed_serializer
          end

          def scope_includes
            expand_list.include?('files') ? [files: [:file_attachment, { market: :market_countries }]] : []
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          def read_actions
            super + %w[types]
          end

          private

          def build_subclassed_resource(klass, attrs)
            current_store.data_feeds.build(attrs.merge(type: klass.sti_name))
          end
        end
      end
    end
  end
end
