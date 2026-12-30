module Spree
  module Api
    module V3
      module Store
        module Carts
          class PaymentSessionsController < Store::BaseController
            include Spree::Api::V3::CartResolvable
            include Spree::Api::V3::OrderLock

            accepts_customer_grant 'dev.ucp.shopping.checkout:manage', only: %i[create show update complete]

            before_action :find_cart!
            before_action :set_payment_session, only: [:show, :update, :complete]

            request_params 'CreatePaymentSessionParams', action: :create do |body|
              body.attribute :payment_method_id, :id, required: true, example: 'pm_abc123'
              body.attribute :amount, :decimal,
                example: '99.99',
                description: 'Defaults to the order total minus store credits.'
              body.attribute :external_data, :hash, description: 'Provider-specific data passed to the gateway.'
            end

            request_params 'UpdatePaymentSessionParams', action: :update do |body|
              body.attribute :amount, :decimal, example: '50.00'
              body.attribute :external_data, :hash, description: 'Provider-specific data to update.'
            end

            request_params 'CompletePaymentSessionParams', action: :complete do |body|
              body.attribute :session_result, :string, description: 'Provider-specific session result token.'
              body.attribute :external_data, :hash, description: 'Provider-specific completion data.'
            end

            # POST /api/v3/store/carts/:cart_id/payment_sessions
            def create
              with_order_lock do
                payment_method = current_store.payment_methods.active.storefront_visible.
                                 find_by_prefix_id!(permitted_params[:payment_method_id])

                # Rules apply here too, so a method they exclude cannot be
                # reached by naming its id.
                return render_payment_method_unavailable unless payment_method.eligible_for_order?(@cart)
                return render_payment_method_unavailable unless reachable_by_caller?(payment_method)

                refusal_code = company_refusal_code
                return render_company_refused(refusal_code) if refusal_code

                @payment_session = payment_method.create_payment_session(
                  order: @cart,
                  amount: permitted_params[:amount],
                  external_data: permitted_params[:external_data] || {},
                  **({ attach_customer_profile: false } if customer_grant.present?).to_h
                )

                if @payment_session.persisted?
                  render json: serialize_resource(@payment_session), status: :created
                else
                  render_errors(@payment_session.errors)
                end
              end
            end

            # GET /api/v3/store/carts/:cart_id/payment_sessions/:id
            def show
              render json: serialize_resource(@payment_session)
            end

            # PATCH /api/v3/store/carts/:cart_id/payment_sessions/:id
            def update
              with_order_lock do
                @payment_session.reload
                # The cart may have changed since the session was created, and
                # a new amount must still be one the rules allow.
                return render_payment_method_unavailable unless @payment_session.payment_method.eligible_for_order?(@cart)
                refusal_code = company_refusal_code
                return render_company_refused(refusal_code) if refusal_code

                # Its provider-side payment is in the old currency, and the cart cancels it.
                return render_currency_changed unless @payment_session.currency.to_s.casecmp?(@cart.currency.to_s)

                @payment_session.payment_method.update_payment_session(
                  payment_session: @payment_session,
                  amount: permitted_params[:amount],
                  external_data: permitted_params[:external_data] || {}
                )

                if @payment_session.errors.empty?
                  render json: serialize_resource(@payment_session.reload)
                else
                  render_errors(@payment_session.errors)
                end
              end
            end

            # PATCH /api/v3/store/carts/:cart_id/payment_sessions/:id/complete
            #
            # Deliberately not wrapped in with_order_lock: the workflow verifies
            # the session with the gateway from an external_step, and holding a
            # row lock across that round trip is what the boundary exists to
            # prevent. Concurrency is enforced where the invariant lives —
            # PaymentSession#settle_payment! takes the owner's row lock around
            # the local settlement, so a confirm racing the webhook (or a
            # double-submitted confirm) records the capture exactly once, and a
            # replay on a completed session is an idempotent success.
            def complete
              # Only a session the gateway has not been asked about yet: one
              # already completed answers with its result, and one in flight
              # may already hold the buyer's money. Its status is read after
              # the standing, so a session completed meanwhile is not refused.
              refusal_code = company_refusal_code
              return render_company_refused(refusal_code) if refusal_code && @payment_session.reload.pending?

              result = Spree.payment_session_complete_workflow.call(
                payment_session: @payment_session.reload,
                params: complete_params
              )

              if result.success? && @payment_session.errors.empty?
                render json: serialize_resource(result.value)
              elsif result.success?
                render_errors(@payment_session.errors)
              elsif result.error.code.present?
                render_service_error(result.error)
              else
                render_result_error(result)
              end
            end

            protected

            def serializer_class
              Spree.api.payment_session_serializer
            end

            def permitted_params
              params.permit(*declared_permitted_attributes, *Spree::PaymentSession.additional_permitted_attributes)
            end

            def complete_params
              params.permit(*declared_permitted_attributes)
            end

            private

            def set_payment_session
              @payment_session = @cart.payment_sessions.find_by_prefix_id(params[:id]) ||
                                 @cart.payment_sessions.find_by!(external_id: params[:id])
              return unless customer_profile_off_limits?
              return if reachable_by_caller?(@payment_session.payment_method) && !@payment_session.customer_profile_attached?

              raise ActiveRecord::RecordNotFound.new(nil, Spree::PaymentSession.name)
            end

            # What a session answers can unlock the payment methods the
            # customer saved with the provider. An application pays with its
            # own, so it opens sessions apart from the customer's profile there
            # and, on a customer's cart, reaches no others.
            def customer_profile_off_limits?
              customer_grant.present? && @cart.customer_id.present?
            end

            # Asked on a guest's cart too: the customer may adopt it after the
            # session opened, and the application still has to reach it then.
            def reachable_by_caller?(payment_method)
              customer_grant.nil? || payment_method.payment_sessions_without_customer_profile_supported?
            end

            def serialize_resource(resource)
              serializer_class.new(resource, params: serializer_params).to_h
            end

            # Checkout refuses a cart naming a company its buyer has left, and
            # one without an active company on a channel that requires it.
            # Money taken for either would be stranded on the cart.
            def company_refusal_code
              @cart.company_standing_lost? ? 'company_unavailable' : @cart.company_requirement_code
            end

            def render_company_refused(code)
              render_error(
                code: code,
                message: I18n.t("spree.checkout_requirements.#{code}"),
                status: :unprocessable_content
              )
            end

            def render_currency_changed
              render_error(
                code: 'currency_changed',
                message: I18n.t('spree.api.v3.payments.currency_changed'),
                status: :unprocessable_content
              )
            end

            def render_payment_method_unavailable
              render_error(
                code: 'payment_method_unavailable',
                message: I18n.t('spree.api.v3.payments.method_unavailable'),
                status: :unprocessable_content
              )
            end

            protected

            # Payment confirmation races cart completion (a webhook can finish
            # checkout before the customer returns) — only the idempotent
            # confirm replay resolves completed carts. Creating or updating a
            # session on a finished checkout stays a 404.
            #
            # A session on a customer's cart is opened against that customer's
            # profile at the gateway, and its provider data can unlock their
            # saved payment methods, so every action here needs the owner.
            def find_cart!
              super(include_completed: action_name == 'complete')
              authorize_cart_owner!
            end
          end
        end
      end
    end
  end
end