module Spree
  module Api
    module V3
      module Admin
        class ActivitySerializer < V3::BaseSerializer
          typelize subject_type: [:string, comment: 'What kind of record the timeline belongs to, such as `order`.'],
                   subject_id: :string,
                   kind: [:string, comment: 'The event that recorded the entry (`payment.completed`), or `comment`.'],
                   category: [:string,
                              comment: 'What the timeline groups it under: order, payments, fulfillment, changes, returns, emails, comments.'],
                   body: [:string, nullable: true, comment: 'The comment, for a `comment` entry.'],
                   details: ['Record<string, unknown>', nullable: true, comment: 'What the entry shows. Its keys depend on the kind.'],
                   edited_at: [:string, nullable: true, comment: 'When a comment was last edited.'],
                   editable_until: [:string, nullable: true, comment: 'Until when its author can edit a comment.'],
                   order_change_id: [:string, nullable: true],
                   # Expanded, it is null on an entry no order change made.
                   order_change: ['OrderChange', optional: true, nullable: true],
                   actor_id: [:string, nullable: true],
                   actor_type: [:string, nullable: true, enum: Spree::Actor::BUILT_IN_KINDS, enum_type_name: 'ActorKind']

          attributes :kind, :category, :body, created_at: :iso8601, edited_at: :iso8601, editable_until: :iso8601

          attribute :details do |activity|
            activity.details_for(payment_records: params[:payment_records], refund_records: params[:refund_records])
          end

          attribute :subject_type do |activity|
            Spree::Base.polymorphic_api_type(activity.subject_type)
          end

          attribute :subject_id, &:subject_prefixed_id

          attribute :order_change_id do |activity|
            Spree::OrderChange.prefixed_id_for(activity.order_change_id)
          end

          actor_attributes :actor

          one :order_change, resource: proc { Spree.api.admin_order_change_serializer }, if: proc { expand?('order_change') }
        end
      end
    end
  end
end
