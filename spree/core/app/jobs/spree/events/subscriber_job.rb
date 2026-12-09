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

      # An event carrying a live credential (a password reset token, a guest
      # cart token) has its payload encrypted while the job waits in the queue.
      before_enqueue do |job|
        subscriber_class_name, event_hash, *rest = job.arguments
        job.arguments = [subscriber_class_name, self.class.encrypt_credentials(event_hash), *rest]
      end

      # @param event_hash [Hash] the event data as a hash
      # @return [Hash] the event data, with the payload wrapped in a
      #   {Spree::JobSecret} when it holds a credential
      def self.encrypt_credentials(event_hash)
        return event_hash unless event_hash.is_a?(Hash)

        payload_key = event_hash.key?(:payload) ? :payload : 'payload'
        payload = event_hash[payload_key]
        return event_hash unless payload.is_a?(Hash)
        return event_hash unless Spree::WebhookPayloadRedaction.credentials?(event_hash[:name] || event_hash['name'], payload)

        event_hash.merge(payload_key => Spree::JobSecret.new(payload))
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
        event_hash[:payload] = Spree::JobSecret.reveal(event_hash[:payload])
        Spree::Event.new(**event_hash.slice(:id, :name, :store_id, :payload, :metadata, :created_at))
      end
    end
  end
end
