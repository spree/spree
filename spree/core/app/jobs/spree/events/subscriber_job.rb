# frozen_string_literal: true

module Spree
  module Events
    # Job for executing subscribers asynchronously.
    #
    # When subscribers are configured to run async (the default),
    # this job is enqueued to handle the event processing in the background.
    #
    # @example Direct usage (typically called by the adapter)
    #   Spree::Events::SubscriberJob.perform_later(
    #     'MySubscriber',
    #     { name: 'order.placed', payload: {...}, ... }
    #   )
    #
    class SubscriberJob < Spree::BaseJob
      queue_as Spree.queues.events

      # Subscribers run user-defined code that can hit external services; broad retry
      # is intentional.
      retry_on StandardError, wait: :polynomially_longer, attempts: 3

      discard_on ActiveJob::DeserializationError do |job, error|
        Rails.error.report(error, context: {
          subscriber: job.arguments.first,
          event: job.arguments.second
        })
      end

      # The event as this job's argument. Credentials in the payload (a password
      # reset token, a guest cart token) are swapped for a placeholder and
      # carried encrypted beside it, so the queue never holds them readable.
      #
      # @param event [Spree::Event]
      # @return [Hash]
      def self.event_argument(event)
        event_hash = event.to_h
        redacted, secrets = Spree::WebhookPayloadRedaction.split('name' => event.name, 'data' => event.payload)
        return event_hash if secrets.empty?

        event_hash.merge('payload' => redacted['data'], 'payload_secrets' => Spree::JobSecret.encrypt(secrets))
      end

      # @param subscriber_class_name [String] The subscriber class name
      # @param event_hash [Hash] The event data as a hash
      def perform(subscriber_class_name, event_hash)
        subscriber_class = subscriber_class_name.constantize
        event = reconstruct_event(event_hash)

        if subscriber_class < Spree::Subscriber
          subscriber_class.new.call(event)
        elsif subscriber_class.respond_to?(:call)
          subscriber_class.call(event)
        else
          raise ArgumentError, "#{subscriber_class_name} is not a valid subscriber"
        end
      rescue NameError => e
        Rails.error.report(e, context: {
          subscriber: subscriber_class_name,
          event_name: event_hash[:name] || event_hash['name']
        })
        raise
      end

      private

      def reconstruct_event(event_hash)
        event_hash = event_hash.deep_symbolize_keys
        secrets = Spree::JobSecret.decrypt(event_hash[:payload_secrets])
        event_hash[:payload] = Spree::WebhookPayloadRedaction.merge({ data: event_hash[:payload] }, secrets)[:data] if secrets.present?
        Spree::Event.new(**event_hash.slice(:id, :name, :store_id, :payload, :metadata, :created_at))
      end
    end
  end
end
