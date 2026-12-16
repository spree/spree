module Spree
  module Api
    module V3
      module Seller
        module Orders
          # The parcels this seller owes on one of their orders.
          #
          # Shipping, cancelling and splitting are the operator's workflows,
          # shared through the concern, so the customer email, the label
          # purchase and the extension hooks all happen exactly as they do
          # when the marketplace ships on the seller's behalf.
          #
          # What is here is what makes them the seller's: the order comes from
          # `current_seller_orders`, so a fulfillment on somebody else's order
          # reads as missing rather than denied, and both the goods that may
          # be split and the shelves they ship from are the seller's own.
          #
          # No `mark_delivered` and no `create`: that goods arrived is the
          # buyer's word rather than the sender's, and a parcel comes into
          # being from the order, not from the seller.
          #
          # Gated on `fulfillments` rather than `orders`, so a packer holding
          # only `write_fulfillments` can ship. The order is still found
          # through `current_seller_orders`, which is the tenancy.
          class FulfillmentsController < BaseController
            include Spree::Api::V3::Orders::FulfillmentActions

            scoped_resource :fulfillments

            before_action :set_resource, only: [:show, :update, :fulfill, :cancel, :split]
            before_action :require_orders_permission_to_reprice!, only: [:update, :fulfill, :split]

            request_params :fulfillment do |body|
              body.attribute :tracking, :string, nullable: true
              body.attribute :tracking_carrier, :string, nullable: true
              body.attribute :stock_location_id, :id,
                description: "One of this seller's own stock locations; the rates requote from there."
              body.attribute :selected_delivery_rate_id, :id,
                description: 'One of the rates quoted for this parcel from its current origin.'
            end

            request_params 'FulfillmentFulfillParams', action: :fulfill do |body|
              body.attribute :tracking, :string, description: 'Carrier tracking number.'
              body.attribute :tracking_carrier, :string, description: 'Carrier name.'
              body.attribute :notify_customer, :boolean, description: 'Send the dispatch email (default true).'
              body.attribute :items, :array,
                description: 'Ship only these lines; the rest split onto a new fulfillment.' do |item|
                item.attribute :item_id, :id, required: true, description: 'Prefixed line item ID.'
                item.attribute :quantity, :integer, required: true
              end
            end

            request_params 'FulfillmentSplitParams', action: :split do |body|
              body.attribute :variant_id, :id, required: true, description: 'The variant being moved out.'
              body.attribute :quantity, :integer, required: true
              body.attribute :stock_location_id, :id,
                description: "One of this seller's own stock locations. Defaults to the source fulfillment's location."
            end

            protected

            # The base asks for `update` on the order, which only `orders`
            # grants.
            def authorize_order_access!
              authorize!(parent_ability_action, Spree::Fulfillment)
            end

            # A new rate or origin, a split and a partial shipment reprice the
            # order, which is `write_orders`'s. Tracking and shipping the whole
            # parcel need only `write_fulfillments`.
            def require_orders_permission_to_reprice!
              reprices = case action_name
                         when 'update' then params.key?(:selected_delivery_rate_id) || params.key?(:stock_location_id)
                         when 'fulfill' then params.key?(:items)
                         else true
                         end
              render_missing_permission('write_orders') if reprices && !holds_permission?('write_orders')
            end

            def serializer_class
              Spree.api.seller_fulfillment_serializer
            end

            def collection_includes
              [:deliveries, :shipping_labels, :fulfillment_items]
            end

            def permitted_params
              params.permit(*declared_permitted_attributes)
            end

            private

            # What may be split out is what this parcel is actually carrying,
            # resolved through the order rather than the catalogue.
            def variant_for_split
              @order.variants.find_by_prefix_id!(params[:variant_id])
            end

            # The seller's own shelves only — defaulting to where this parcel
            # already sits.
            def stock_location_for_split
              return @resource.stock_location if params[:stock_location_id].blank?

              seller_stock_location!(params[:stock_location_id])
            end

            # The workflow assigns the origin raw, so the prefixed id is
            # resolved through the seller's own shelves first — a marketplace
            # warehouse 404s here rather than reaching the assignment.
            def update_attributes
              attributes = permitted_params.to_h

              if permitted_params[:stock_location_id].present?
                attributes['stock_location_id'] =
                  seller_stock_location!(permitted_params[:stock_location_id]).id
              end

              attributes
            end

            def seller_stock_location!(id)
              current_seller.stock_locations.find_by_prefix_id!(id)
            end
          end
        end
      end
    end
  end
end
