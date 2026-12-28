module Spree
  module Api
    module V3
      module Webhooks
        class PaymentsController < ActionController::API
          include ActionController::RateLimiting

          # Must render — instance_exec'd in a before_action, where only
          # render/redirect halts the chain.
          RATE_LIMIT_RESPONSE = -> {
            response.headers['Retry-After'] = '60'
            render json: { error: { code: 'rate_limit_exceeded', message: 'Too many requests' } },
                   status: :too_many_requests
          }

          rate_limit to: 120, within: 1.minute,
                     store: Rails.cache,
                     by: -> { request.remote_ip },
                     with: RATE_LIMIT_RESPONSE

          # POST /api/v3/webhooks/payments/:payment_method_id
          #
          # Verifies the webhook signature synchronously (returns 401 if invalid),
          # then enqueues async processing and returns 200 immediately.
          def create
            # By id alone: providers call back without an API key or store
            # header, so the request cannot name the store — the record does.
            # The signature check below, against the record's own secret, is
            # what authenticates the request.
            payment_method = Spree::PaymentMethod.find_by_prefix_id!(params[:payment_method_id])
            Spree::Current.store = payment_method.store

            # Signature verification must be synchronous — invalid = 401
            result = payment_method.parse_webhook_event(request.raw_post, request.headers)

            # Unsupported event — acknowledge receipt
            return head :ok if result.nil?

            # Process asynchronously — gateways have timeout limits and will
            # retry on timeouts, so we must return 200 quickly. A delivery that
            # could not be queued is refused, so the provider sends it again;
            # perform_later answers false rather than the job when it was not.
            return head :service_unavailable unless enqueue(payment_method, result)

            head :ok
          rescue Spree::PaymentMethod::WebhookSignatureError
            head :unauthorized
          rescue Spree::PaymentMethod::WebhookSessionPendingError
            head :service_unavailable
          rescue ActiveRecord::RecordNotFound
            head :not_found
          rescue StandardError => e
            Rails.error.report(e, source: 'spree.webhooks.payments')
            head :ok
          end

          private

          # The outcome of a capture, void or refund the provider accepted
          # earlier names its record by reference (PaymentMethod#parse_webhook_event).
          def enqueue(payment_method, result)
            if result.key?(:reference)
              enqueue_modification(payment_method, result)
            else
              Spree::Payments::HandleWebhookJob.set(wait: session_outcome_wait(payment_method, result[:action])).perform_later(
                payment_method_id: payment_method.id,
                action: result[:action].to_s,
                payment_session_id: result[:payment_session].id,
                metadata: result[:metadata] || {}
              )
            end
          # Any adapter error, not only Active Job's own, means nothing was queued.
          rescue StandardError => e
            Rails.error.report(e, handled: true, source: 'spree.webhooks.payments')
            nil
          end

          # Long enough for the checkout request the outcome may race to finish.
          def session_outcome_wait(payment_method, action)
            return 0.seconds if action == :failed && !payment_method.delay_session_failure_webhooks?

            30.seconds
          end

          def enqueue_modification(payment_method, result)
            Spree::Payments::HandleModificationWebhookJob.perform_later(
              payment_method_id: payment_method.id,
              action: result[:action].to_s,
              reference: result[:reference].to_s,
              payment_id: result[:payment]&.id,
              metadata: result[:metadata] || {},
              received_at: Time.current.iso8601
            )
          end
        end
      end
    end
  end
end
