module Spree
  module Api
    module V3
      module Admin
        module Orders
          # Changes to a placed order (docs/plans/6.1-order-change-substrate.md).
          #
          # A caller that knows the whole change previews it, then creates it
          # with `confirm: true` — one request, all or nothing. Created without
          # `confirm`, the set waits as `requested` for a later confirm or
          # cancel. Drafts are edited directly through the order, never here.
          class OrderChangesController < BaseController
            # A subject of the `orders` catalog resource, like returns.
            scoped_resource :orders

            request_params :order_change do |body|
              body.attribute :actions, :array,
                             of: Spree::Api::V3::Admin::OrderChangeActionRequestSchema,
                             required: true, on: :create, only: :create, permit: false,
                             description: 'The changes, applied in order.'
              body.attribute :confirm, :boolean,
                             only: :create, permit: false,
                             description: 'Apply the change at once. Omitted or false, it waits as `requested` for a confirm or cancel.'
              body.attribute :metadata, :hash, only: :create
            end

            request_params 'OrderChangePreviewParams', action: :preview do |body|
              body.attribute :actions, :array,
                             of: Spree::Api::V3::Admin::OrderChangeActionRequestSchema,
                             required: true, permit: false,
                             description: 'The changes to preview. Nothing is saved.'
            end

            before_action :set_resource, only: [:show, :confirm, :cancel]
            before_action :ensure_actions_are_objects, only: [:create, :preview]

            # POST /api/v3/admin/orders/:order_id/order_changes
            def create
              authorize!(:create, Spree::OrderChange)

              with_order_lock do
                result = Spree.order_change_apply_service.call(
                  order: @order,
                  actions: actions_param,
                  requested_by: current_actor,
                  confirm: params.fetch(:confirm, nil).to_b,
                  # Unnormalized: metadata is the caller's own data, and an
                  # id-looking value in it is not one of ours to decode.
                  metadata: params.permit(*declared_permitted_attributes)[:metadata].to_h
                )

                render_result(result, status: :created)
              end
            end

            # POST /api/v3/admin/orders/:order_id/order_changes/preview
            def preview
              authorize!(:create, Spree::OrderChange)

              result = Spree.order_change_preview_service.call(
                order: @order, actions: actions_param, requested_by: current_actor
              )
              if result.success?
                render json: Spree.api.admin_order_change_preview_serializer.new(result.value, params: serializer_params).to_h
              else
                render_result_error(result)
              end
            end

            # PATCH /api/v3/admin/orders/:order_id/order_changes/:id/confirm
            def confirm
              with_order_lock do
                render_result(Spree.order_change_confirm_workflow.call(order_change: @resource, confirmed_by: current_actor))
              end
            end

            # PATCH /api/v3/admin/orders/:order_id/order_changes/:id/cancel
            def cancel
              render_result(Spree.order_change_cancel_workflow.call(order_change: @resource, canceled_by: current_actor))
            end

            # What the variant payload reads, loaded only when it is expanded.
            # The order timeline expands the same actions.
            def self.variant_includes
              [:product, :prices, :external_references,
               { stock_levels: [:stock_location, :active_stock_reservations] },
               { option_values: :option_type },
               { primary_media: [{ attachment_attachment: :blob }, { poster_attachment: :blob }] }]
            end

            protected

            def model_class
              Spree::OrderChange
            end

            def serializer_class
              Spree.api.admin_order_change_serializer
            end

            def collection_includes
              actions = [:fulfillment, :delivery_method]
              actions << { variant: self.class.variant_includes } if expand_list.include?('actions.variant')

              [:order, :return, :exchange, :claim, { actions: actions }] + (%w[requested_by confirmed_by canceled_by] & expand_list).map(&:to_sym)
            end

            private

            def ensure_actions_are_objects
              return if Array(params[:actions]).all?(ActionController::Parameters)

              render_service_error(:order_change_actions_malformed)
            end

            # Every id resolves through this order or this store, so a payload
            # cannot name another order's line or another store's variant —
            # one query per kind of record, however many actions there are.
            def actions_param
              @actions_param ||= begin
                actions = Array(params[:actions]).map do |action|
                  action.permit(:kind, :line_item_id, :variant_id, :quantity, :discount_id, :label, :value, :value_type, :amount,
                                :fee_id, :fee_kind, :fulfillment_id)
                end
                line_items = resolve_ids(@order.line_items.includes(:variant), actions.pluck(:line_item_id))
                variants = resolve_ids(current_store.variants, actions.pluck(:variant_id))
                discounts = resolve_ids(@order.discounts, actions.pluck(:discount_id))
                fees = resolve_ids(@order.fees, actions.pluck(:fee_id))
                fulfillments = resolve_ids(@order.fulfillments, actions.pluck(:fulfillment_id))

                actions.map do |action|
                  {
                    kind: action[:kind].to_s,
                    line_item: line_items[action[:line_item_id]],
                    variant: variants[action[:variant_id]],
                    quantity: whole_number(action[:quantity]),
                    discount: discounts[action[:discount_id]],
                    fee: fees[action[:fee_id]],
                    fee_kind: action[:fee_kind].presence,
                    fulfillment: fulfillments[action[:fulfillment_id]],
                    label: action[:label].presence,
                    value: discount_value(action),
                    value_type: action[:value_type].presence,
                    amount: action_decimal(action[:amount], @order.currency)
                  }.compact
                end
              end
            end

            # A whole number as an Integer; anything else as sent, so the
            # action refuses `3.7` or `"3abc"` rather than saving what to_i
            # made of it.
            def whole_number(value)
              return if value.blank?

              Integer(value.to_s, 10, exception: false) || value
            end

            # A flat discount is money in the order's currency; a percentage is a rate.
            def discount_value(action)
              action_decimal(action[:value], (@order.currency unless action[:value_type] == 'percent'))
            end

            # Money when +currency+ is given, a plain rate otherwise; either
            # way a canonical decimal string, reported against `actions`.
            def action_decimal(value, currency = nil)
              currency ? Spree::Money::Rounding.parse_canonical(value, currency) : Spree::Money::Rounding.parse_canonical_decimal(value)
            rescue Spree::Money::InvalidFormat => e
              raise Spree::Money::InvalidFormat.new(e.message, field: :actions)
            end

            # Records by the prefixed id asked for; any id outside +scope+ is a
            # RecordNotFound.
            def resolve_ids(scope, prefixed_ids)
              prefixed_ids = prefixed_ids.compact_blank.uniq
              return {} if prefixed_ids.empty?

              records = scope.where(id: prefixed_ids.map { |prefixed_id| scope.model.decode_prefixed_id(prefixed_id) }).index_by(&:prefixed_id)
              missing = prefixed_ids - records.keys
              raise ActiveRecord::RecordNotFound.new("Couldn't find #{scope.model.name} '#{missing.first}'", scope.model.name) if missing.any?

              records
            end
          end
        end
      end
    end
  end
end
