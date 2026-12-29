module Spree
  module Api
    module V3
      module Admin
        module Orders
          class PaymentsController < BaseController
            scoped_resource :payments

            request_params :payment do |body|
              body.attribute :payment_method_id, :id, required: true, on: :create
              body.attribute :amount, :decimal,
                             description: 'Defaults to what the order still owes after the payments already recorded on it ' \
                                          '(failed, invalid and void payments are not counted).'
              body.attribute :source_id, :id,
                             description: "A saved payment source of the order's customer (a credit card), charged with no " \
                                          'buyer present. Used only by payment methods that require a source, and refused ' \
                                          'for one that cannot charge it unattended (`unattended_payments_supported` is false).'
            end

            request_params 'PaymentCaptureParams', action: :capture do |body|
              body.attribute :amount, :decimal,
                             description: 'Captures part of the authorized amount. Defaults to all of it, ' \
                                          'or to what the order still owes when that is less. A capture another ' \
                                          'payment is waiting on its provider to confirm counts as paid.'
            end

            before_action :set_resource, only: [:show, :capture, :void, :authorize]

            # POST /api/v3/admin/orders/:order_id/payments
            #
            # Supports off-session admin charges by passing `source_id` referencing a
            # saved payment source (e.g. a Spree::CreditCard owned by the order's customer).
            # The source must belong to the customer assigned to the order.
            def create
              with_order_lock do
                # Managing payments is enough to pick any of the store's payment
                # methods. A caller who reads settings stays bound by the
                # ability's rules, as the payment methods list binds them.
                payment_methods = current_store.payment_methods
                if holds_permission?('read_settings')
                  payment_methods = payment_methods.accessible_by(current_ability, :show)
                end
                payment_method = payment_methods.find_by_prefix_id!(params[:payment_method_id])
                # The default is what the order still owes beside the payments
                # already recorded, which is nothing once they cover it — a zero
                # payment is refused the same way a zero amount is.
                amount = money_param(:amount, @parent.currency) || @parent.amount_left_to_pay
                raise Spree::Money::InvalidFormat.new('must be greater than 0', field: :amount) unless amount.positive?

                @resource = @parent.payments.build(amount: amount, payment_method: payment_method)

                if params[:source_id].present? && payment_method.source_required?
                  unless payment_method.unattended_payments_supported?
                    @resource.errors.add(:base, I18n.t('spree.payment_method_cannot_charge_saved_source'))
                    next render_validation_error(@resource.errors)
                  end

                  @resource.source = find_source!(payment_method, params[:source_id])
                end

                authorize_resource!(@resource, :create)

                render_validation_error(@resource.errors) unless @resource.save
              end
              return if performed?

              # Gateway I/O — outside the order lock. A source that cannot be
              # profiled must not linger on a half-created payment; the old
              # after_save callback rolled the whole save back.
              begin
                @resource.create_payment_profile if @resource.profiles_supported?
              rescue Spree::Core::GatewayError => e
                @resource.destroy
                return render_service_error(e.message)
              end

              render json: serialize_resource(@resource), status: :created
            end

            # PATCH /api/v3/admin/orders/:order_id/payments/:id/capture
            #
            # Capture and void deliberately skip with_order_lock: the workflows
            # call the gateway from an external_step, and holding a row lock
            # across a network round trip is exactly what that boundary exists
            # to prevent. Both flows are idempotent on replay — an
            # already-captured or already-void payment returns success.
            def capture
              amount = money_param(:amount, @resource.currency)
              unless amount.nil? || amount.positive?
                raise Spree::Money::InvalidFormat.new('must be greater than 0', field: :amount)
              end

              result = Spree.payment_capture_workflow.call(payment: @resource, amount: amount)

              render_result(result)
            end

            # PATCH /api/v3/admin/orders/:order_id/payments/:id/void
            def void
              result = Spree.payment_void_workflow.call(payment: @resource)

              render_result(result)
            end

            # PATCH /api/v3/admin/orders/:order_id/payments/:id/authorize
            #
            # Asks the gateway to authorize a payment on its saved source, with no
            # buyer present: one not charged yet, or declined or unanswered. Outside
            # the order lock, as capture is: the workflow takes its own.
            def authorize
              return render_service_error(I18n.t('spree.payment_not_authorizable')) unless @resource.can_authorize?

              render_result(Spree.payment_process_workflow.call(payment: @resource, action: :authorize))
            end

            protected

            def model_class
              Spree::Payment
            end

            # Read-only here: the payment provider writes them, and a capture
            # or refund is sent to the payment they name.
            def external_reference_params
              []
            end

            # Read by can_authorize, can_capture, captured_amount and the
            # number, which counts the order's earlier payments.
            def collection_includes
              [:payment_method, :capture_events, :payment_session, :source, :external_references, { order: :payments }]
            end

            def serializer_class
              Spree.api.admin_payment_serializer
            end

            # Saved-source charges require an order customer — sources are scoped
            # to that customer to prevent attaching customer A's card to
            # customer B's order. Refuse if no customer is assigned. Cards are
            # also scoped to this payment method.
            def find_source!(payment_method, source_id)
              raise ActiveRecord::RecordNotFound unless @parent.customer

              @parent.customer.credit_cards.where(payment_method: payment_method).find_by_prefix_id!(source_id)
            end
          end
        end
      end
    end
  end
end
