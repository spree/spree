module Spree
  module Api
    module V3
      # A record's timeline, newest first, and the comments staff leave on it
      # (docs/plans/6.1-order-timeline.md). Included by the controller nested
      # under each record that has a timeline, which supplies the parent, its
      # permission scope and any expansions of its own.
      #
      # Entries are written by the steps they record; the only thing written
      # here is a comment, which only its author edits or deletes.
      module ActivityActions
        extend ActiveSupport::Concern

        included do
          before_action :ensure_comment_author, only: [:update, :destroy]

          request_params :activity do |body|
            body.attribute :body, :string, required: true, description: 'The comment.'
          end
        end

        # POST .../activities
        def create
          @resource = @parent.activities.comments.new(body: permitted_params[:body], actor: current_actor)
          authorize_resource!(@resource, :create)

          save_and_render(@resource, status: :created)
        end

        protected

        def ensure_comment_author
          return if !@resource.comment? || @resource.actor == current_actor

          message = I18n.t(action_name == 'update' ? 'spree.activity_not_editable' : 'spree.activity_not_deletable')
          render_error(code: ErrorHandler::ERROR_CODES[:access_denied], message: message, status: :forbidden)
        end

        def model_class
          Spree::Activity
        end

        def serializer_class
          Spree.api.admin_activity_serializer
        end

        def collection_includes
          expand_list.include?('actor') ? [:actor] : []
        end

        # Newest first unless the caller sorts.
        def apply_collection_sort(collection)
          sort_param.present? ? collection : collection.order(created_at: :desc, id: :desc)
        end
      end
    end
  end
end
