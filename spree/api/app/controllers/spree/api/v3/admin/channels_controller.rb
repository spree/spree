module Spree
  module Api
    module V3
      module Admin
        class ChannelsController < ResourceController
          scoped_resource :settings

          request_params :channel do |body|
            body.attribute :name, :string, required: true, on: :create, example: 'Point of Sale'
            body.attribute :code, :string,
              example: 'pos',
              description: 'URL-safe slug, derived from `name` when blank (`Point of Sale` becomes `point-of-sale`).'
            body.attribute :active, :boolean
            body.attribute :default, :boolean
            body.attribute :order_routing_strategy, :string,
              nullable: true,
              description: 'Order routing strategy shorthand (built-in: `rules`). Null inherits the store setting.'
            body.attribute(
              :storefront_access, :string,
              nullable: true,
              choices: Spree::Channel::Gating::STOREFRONT_ACCESS,
              description: 'What visitors can see. Under company_required, signed-in buyers without an active company also get ' \
                           'no prices or checkout. Null inherits the store setting.'
            )
            body.attribute :guest_checkout, :boolean,
              nullable: true,
              description: 'Whether guests can check out without an account. Null inherits the store setting.'
            body.attribute :default_catalog_id, :id,
              nullable: true,
              description: 'Catalog (`cat_...`) shown to shoppers no company or customer group catalog covers. Null means every product published on the channel.'
            body.attribute :stock_location_ids, :array, of: :id,
              description: 'Stock locations (`sloc_...`) that fulfill this channel. Replaces the whole set; an empty list means every location of the store.'
            body.attribute :create_publishable_api_key, :boolean,
                           only: :create,
                           description: 'Also create a publishable API key bound to the new channel. Ignored without permission to create API keys.'
          end

          request_params 'ChannelAddProductsParams', action: :add_products do |body|
            body.attribute :product_ids, :array, of: :id, required: true
            body.attribute :published_at, :datetime,
              nullable: true,
              description: 'When the publications go live. Null means immediately.'
            body.attribute :unpublished_at, :datetime,
              nullable: true,
              description: 'When the publications come down. Null means never.'
          end

          request_params 'ChannelRemoveProductsParams', action: :remove_products do |body|
            body.attribute :product_ids, :array, of: :id, required: true
          end

          # Categories and collections are published on a channel in bulk the
          # way products are: a channel added to a running store starts with
          # none of them, and these fill it.
          { categories: Spree::Category, collections: Spree::Collection }.each do |records, model|
            ids_param = :"#{records.to_s.singularize}_ids"

            request_params "ChannelAdd#{records.to_s.camelize}Params", action: :"add_#{records}" do |body|
              body.attribute ids_param, :array, of: :id, required: true
              body.attribute :published_at, :datetime, nullable: true,
                                                       description: 'When the publications go live. Null means immediately.'
              body.attribute :unpublished_at, :datetime, nullable: true,
                                                         description: 'When the publications come down. Null means never.'
            end

            request_params "ChannelRemove#{records.to_s.camelize}Params", action: :"remove_#{records}" do |body|
              body.attribute ids_param, :array, of: :id, required: true
            end

            # POST /api/v3/admin/channels/:id/add_categories, add_collections
            define_method(:"add_#{records}") do
              channel = find_resource
              authorize! :update, channel

              count = channel.publish_records(model, scoped_record_ids(records, ids_param),
                                              published_at: params[:published_at].presence, unpublished_at: params[:unpublished_at].presence)
              render json: Spree.api.admin_bulk_publication_result_serializer.new({ count: count }).to_h
            end

            # POST /api/v3/admin/channels/:id/remove_categories, remove_collections
            define_method(:"remove_#{records}") do
              channel = find_resource
              authorize! :update, channel

              removed = channel.unpublish_records(model, scoped_record_ids(records, ids_param))
              render json: Spree.api.admin_bulk_publication_result_serializer.new({ count: removed }).to_h
            end
          end

          # POST /api/v3/admin/channels/:id/add_products
          def add_products
            channel = find_resource
            authorize! :update, channel

            count = channel.add_products(
              scoped_product_ids,
              published_at: params[:published_at].presence,
              unpublished_at: params[:unpublished_at].presence
            )
            render json: Spree.api.admin_bulk_product_result_serializer.new({ product_count: count }).to_h
          end

          # POST /api/v3/admin/channels/:id/remove_products
          def remove_products
            channel = find_resource
            authorize! :update, channel

            removed = channel.remove_products(scoped_product_ids)
            render json: Spree.api.admin_bulk_product_result_serializer.new({ product_count: removed }).to_h
          end

          def create
            # Like the API keys endpoint, only a signed-in staff member gets a server-side key.
            @resource = model_class.new(assignable_params.merge(store: current_store, publishable_api_key_server_side: !scope_limited_principal?))
            authorize_resource!(@resource, :create)

            if @resource.save
              render json: serialize_resource(@resource), status: :created
            else
              render_validation_error(@resource.errors)
            end
          end

          def update
            @resource.assign_attributes(assignable_params)

            if @resource.save
              render json: serialize_resource(@resource)
            else
              render_validation_error(@resource.errors)
            end
          end

          protected

          def model_class
            Spree::Channel
          end

          def serializer_class
            Spree.api.admin_channel_serializer
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          # `stock_location_ids` replaces the channel's fulfillment-origin
          # allowlist; empty clears it (= every location). Store-scoped
          # resolution: a foreign location 404s.
          def assignable_params
            attributes = permitted_params.except(:stock_location_ids)
            attributes.delete(:create_publishable_api_key) unless holds_permission?('write_api_keys')

            # An incidental lookup like any other: a foreign catalog 404s.
            if attributes.key?(:default_catalog_id)
              attributes[:default_catalog_id] =
                if attributes[:default_catalog_id].present?
                  current_store.catalogs.find_by_prefix_id!(attributes[:default_catalog_id]).id
                else
                  nil
                end
            end

            if params.key?(:stock_location_ids)
              attributes[:stock_locations] = Array(params[:stock_location_ids]).map do |id|
                current_store.stock_locations.accessible_by(current_ability, :show).find_by_prefix_id!(id)
              end
            end

            attributes
          end

          private

          # Ids from another store, or of records the caller cannot update, are dropped.
          def scoped_record_ids(records, ids_param)
            current_store.public_send(records).accessible_by(current_ability, :update).where(id: decode_prefixed_ids(params[ids_param])).ids
          end

          # Scoped to the current store: a product can only be published to a
          # channel of the store that owns it (products are single-owner via
          # `belongs_to :store`). Foreign product IDs are silently dropped.
          def scoped_product_ids
            ids = decode_prefixed_ids(params[:product_ids])
            current_store.products.accessible_by(current_ability, :update).where(id: ids).ids
          end
        end
      end
    end
  end
end
