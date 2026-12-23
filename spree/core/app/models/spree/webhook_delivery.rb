# frozen_string_literal: true

module Spree
  class WebhookDelivery < Spree.base_class
    has_prefix_id :whd

    belongs_to :webhook_endpoint, class_name: 'Spree::WebhookEndpoint'
    delegate :url, to: :webhook_endpoint

    # Credentials stripped from the persisted payload. Never written to the
    # database — held in memory on a single delivery instance, assigned by
    # WebhookDeliveryJob when it runs. See {Spree::WebhookPayloadRedaction}.
    attr_accessor :payload_secrets

    validates :event_name, presence: true
    validates :payload, presence: true

    ERROR_TYPES = %w[timeout connection_error].freeze

    scope :successful, -> { where(success: true) }
    scope :failed, -> { where(success: false) }
    scope :pending, -> { where(delivered_at: nil) }
    # Not yet delivered: never attempted, or failed recently enough that the
    # delivery job may still retry it. The job's five attempts finish within
    # minutes, so a day leaves room for a backed-up queue.
    RETRY_WINDOW = 1.day
    scope :outstanding, -> { pending.or(failed.where(created_at: RETRY_WINDOW.ago..)) }
    scope :recent, -> { order(created_at: :desc) }
    scope :for_event, ->(event_name) { where(event_name: event_name) }

    # Ransack configuration
    self.whitelisted_ransackable_attributes = %w[event_name response_code execution_time success delivered_at created_at]
    search_by :event_name

    # Event subjects whose permission is not found by class name alone.
    PAYLOAD_SUBJECT_CLASSES = {
      'cart' => 'Spree::Order',
      'customer' => -> { Spree.customer_class },
      'user' => -> { Spree.customer_class },
      'newsletter_subscriber' => -> { Spree.customer_class },
      # A payment session carries the gateway's client secret for the payment.
      'payment_session' => 'Spree::Payment',
      'payment_setup_session' => 'Spree::Payment',
      'price_list_price' => 'Spree::PriceList',
      'price_list_product' => 'Spree::PriceList',
      'product_submission' => 'Spree::Product',
      'seller_user' => 'Spree::Seller'
    }.freeze

    # Event subjects whose payload holds no record of anyone's data.
    PUBLIC_PAYLOAD_SUBJECTS = %w[webhook].freeze

    # The catalog key a caller needs to read this delivery's payload. The
    # payload is the full record the event is about — an order's addresses, a
    # customer's email — so reading the log is no wider than reading the
    # record. A subject no permission scope covers falls back to customer
    # access, since an unknown payload may hold personal data.
    #
    # @return [String, nil] nil when anyone who can read the log may see it
    def payload_permission_key
      self.class.payload_permission_key_for(event_name)
    end

    # The catalog key needed to read the payload of +event_name+.
    #
    # @param event_name [String]
    # @return [String, nil]
    def self.payload_permission_key_for(event_name)
      subject = event_name.to_s.split('.').first.to_s
      return if PUBLIC_PAYLOAD_SUBJECTS.include?(subject)

      source = PAYLOAD_SUBJECT_CLASSES[subject]
      klass = source.respond_to?(:call) ? source.call : (source || "Spree::#{subject.camelize}").to_s.safe_constantize
      scope = Spree.permissions.scope_for_resource(klass)

      scope ? "read_#{scope.name}" : 'read_customers'
    end

    # Check if the delivery was successful
    #
    # @return [Boolean]
    def successful?
      success == true
    end

    # Check if the delivery failed
    #
    # @return [Boolean]
    def failed?
      success == false
    end

    # Check if the delivery is pending
    #
    # @return [Boolean]
    def pending?
      delivered_at.nil?
    end

    # Mark delivery as completed with HTTP response.
    # Triggers auto-disable check on the endpoint after failures.
    #
    # @param response_code [Integer] HTTP response code
    # @param execution_time [Integer] time in milliseconds
    # @param response_body [String] response body from the webhook endpoint
    def complete!(response_code: nil, execution_time:, error_type: nil, request_errors: nil, response_body: nil)
      is_success = response_code.present? && response_code.to_s.start_with?('2')

      update!(
        response_code: response_code,
        execution_time: execution_time,
        error_type: error_type,
        request_errors: request_errors,
        response_body: response_body,
        success: is_success,
        # The job reads the URL and key from this same endpoint instance.
        configuration_version: webhook_endpoint.configuration_version,
        delivered_at: Time.current
      )

      webhook_endpoint.check_auto_disable! unless is_success
    end

    # Payload as it should be sent over the wire.
    #
    # Re-attaches any credentials withheld from the persisted column. Once this
    # record has been reloaded from the database those secrets are gone for
    # good, so a redelivery sends the redacted placeholder — single-use tokens
    # are not replayable anyway.
    #
    # This is deliberate: keeping a recoverable copy would put the credential
    # back at rest, which is what redaction exists to prevent. If a delivery is
    # lost (worker crash between creation and delivery), the customer requests
    # a new reset, which mints a fresh token.
    #
    # @return [Hash]
    def deliverable_payload
      Spree::WebhookPayloadRedaction.merge(payload, payload_secrets)
    end

    # Create a new delivery with the same payload and queue it.
    # Used to retry failed deliveries manually.
    #
    # @return [Spree::WebhookDelivery] the new delivery
    def redeliver!
      new_delivery = webhook_endpoint.webhook_deliveries.create!(
        event_name: event_name,
        event_id: nil, # new delivery, not a duplicate
        payload: payload
      )

      new_delivery.queue_for_delivery!
      new_delivery
    end

    # Queue this delivery for processing.
    # Resolves the job class dynamically since it lives in the api gem.
    def queue_for_delivery!
      'Spree::WebhookDeliveryJob'.constantize.perform_later(id)
    end
  end
end
