module Spree
  module Api
    module V3
      module Admin
        module Orders
          # An order's timeline, newest first, and the comments staff leave
          # on it (docs/plans/6.1-order-timeline.md). Entries are written by
          # the steps they record; the only thing written here is a comment.
          class ActivitiesController < BaseController
            scoped_resource :orders

            before_action :ensure_comment_author, only: [:update, :destroy]

            request_params :order_activity do |body|
              body.attribute :body, :string, required: true, description: 'The comment.'
            end

            # POST /api/v3/admin/orders/:order_id/activities
            def create
              @resource = @parent.activities.comments.new(body: permitted_params[:body], actor: current_actor)
              authorize_resource!(@resource, :create)

              save_and_render(@resource, status: :created)
            end

            protected

            # A comment is edited or deleted only by whoever wrote it.
            def ensure_comment_author
              return if !@resource.comment? || @resource.actor == current_actor

              message = I18n.t(action_name == 'update' ? 'spree.order_activity_not_editable' : 'spree.order_activity_not_deletable')
              render_error(code: ERROR_CODES[:access_denied], message: message, status: :forbidden)
            end

            def model_class
              Spree::OrderActivity
            end

            def serializer_class
              Spree.api.admin_order_activity_serializer
            end

            def collection_includes
              includes = []
              includes << :actor if expand_list.include?('actor')
              if expand_list.any? { |expand| expand.start_with?('order_change') }
                actions = [:fulfillment, :delivery_method]
                actions << { variant: OrderChangesController.variant_includes } if expand_list.include?('order_change.actions.variant')
                includes << { order_change: [:order, :return, :exchange, :claim, { actions: actions }] }
              end
              includes
            end

            # Entries copy payment and refund references, which only callers
            # who may read those records see.
            def serializer_params
              super.merge(payment_records: holds_permission?('read_payments'),
                          refund_records: holds_permission?('read_refunds'))
            end

            # Newest first unless the caller sorts.
            def apply_collection_sort(collection)
              sort_param.present? ? collection : collection.order(created_at: :desc, id: :desc)
            end
          end
        end
      end
    end
  end
end
