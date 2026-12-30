module Spree
  module Api
    module V3
      module Admin
        module Orders
          # An order's timeline and its staff comments (see {ActivityActions}).
          class ActivitiesController < BaseController
            include Spree::Api::V3::ActivityActions

            scoped_resource :orders

            protected

            def collection_includes
              includes = super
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
          end
        end
      end
    end
  end
end
