module Spree
  module Api
    module V3
      module Admin
        module Orders
          class RefundsController < BaseController
            scoped_resource :refunds

            request_params :refund do |body|
              body.attribute :payment_id, :id, required: true, on: :create
              body.attribute :amount, :decimal, required: true, on: :create
              body.attribute :refund_reason_id, :id,
                             description: "Defaults to the store's first refund reason, or to return processing for a refund naming a return."
              body.attribute :originator_id, :id,
                             only: :create,
                             description: 'The return on this order (`ret_…`) the refund pays for. The refund is linked to it, ' \
                                          'cannot exceed what the return is still owed, and marks the return refunded. A return paid by ' \
                                          'several payments is refunded through its own refund action instead.'
            end

            # POST /api/v3/admin/orders/:order_id/refunds
            #
            # Deliberately not wrapped in with_order_lock: the workflow calls
            # the gateway from an external_step, and holding a row lock across
            # a network round trip is exactly what that boundary exists to
            # prevent. Refund#perform! is a no-op on a credited refund, so a
            # double submit cannot credit twice.
            def create
              payment = settlement_payments.accessible_by(current_ability, :update).find_by_prefix_id!(params[:payment_id])
              # Scoped to the store, not just the ability — a reason id from
              # another store must 404, not attach.
              reason = current_store.refund_reasons.accessible_by(current_ability, :show).find_by_prefix_id!(params[:refund_reason_id]) if params[:refund_reason_id].present?
              reason ||= current_store.refund_reasons.accessible_by(current_ability, :show).first

              refund = payment.refunds.build(amount: params[:amount], reason: reason)
              authorize_resource!(refund, :create)

              # Required rather than defaulted: what is left on a payment
              # includes delivery and goods the customer kept.
              if params[:amount].blank?
                refund.errors.add(:amount, :blank)
                return render_validation_error(refund.errors)
              end

              return create_for_return(payment, refund) if params[:originator_id].present?

              result = Spree.refund_create_workflow.call(
                payment: payment,
                amount: params[:amount],
                reason: reason,
                refunder: current_actor,
                # Names which order is being refunded. Only matters when the
                # payment is shared by a split checkout, where it covers several
                # and the payment cannot say which one this is for.
                order: @parent
              )

              render_result(result, status: :created)
            end

            protected

            def model_class
              Spree::Refund
            end

            def serializer_class
              Spree.api.admin_refund_serializer
            end

            # Every refund names the order it put right, so this reads the same
            # for an ordinary order and for one placed in a split checkout,
            # whose payments belong to its group rather than to itself.
            def scope
              Spree::Refund.where(order_id: @parent.id)
            end

            # The payments that can settle this order — its own, or its group's
            # when it was placed alongside others.
            def settlement_payments
              @parent.settlement_payments
            end

            def collection_includes
              [:payment, :reason]
            end

            private

            # A refund for a return settles the return through its own
            # workflow, so the return is marked refunded, its tax credited and
            # `return.refunded` published — as refunding it from the return
            # does. Changing the return takes the right to update it.
            #
            # A zero amount is refused up front: the workflow would close a
            # return that owes nothing without writing a refund, leaving no
            # refund to answer with. With no reason named, the return's own
            # default (return processing) applies, as it does from the return.
            def create_for_return(payment, refund)
              # Returns are an `orders` subject. The ability alone is the
              # staffer's whole authority, which a key or an OAuth grant
              # scoped to refunds must not stretch to closing a return.
              return render_missing_permission('write_orders') unless holds_permission?('write_orders')

              unless params[:amount].to_s.to_d.positive?
                refund.errors.add(:amount, :greater_than, count: 0)
                return render_validation_error(refund.errors)
              end

              return_record = @parent.returns.accessible_by(current_ability, :update).find_by_prefix_id!(params[:originator_id])
              workflow = Spree.return_refund_workflow.new
              result = workflow.call(
                return_record: return_record,
                amount: params[:amount],
                refund_method: 'original_payment',
                refunder: current_actor,
                payment: payment,
                reason: (refund.reason if params[:refund_reason_id].present?)
              )
              return render_result_error(result) if result.failure?

              render json: serialize_resource(workflow.refunds.last), status: :created
            end
          end
        end
      end
    end
  end
end
