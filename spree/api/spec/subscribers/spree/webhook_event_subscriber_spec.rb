# frozen_string_literal: true

require 'spec_helper'

module Spree
  describe WebhookEventSubscriber do
    use_record_fixtures

    let(:store) { @default_store }
    let!(:webhook_endpoint) do
      Spree::WebhookEndpoint.create!(
        name: 'Endpoint 1',
        url: 'https://example.com/webhooks/1',
        store: store,
        subscriptions: ['order.created']
      )
    end
    let(:event_name) { 'order.created' }
    let(:event_payload) { { id: 1, number: 'R123456' } }
    let(:event_id) { SecureRandom.uuid }
    let(:event_created_at) { Time.current }
    let(:event_metadata) { {} }
    let(:event) { double('Event', id: event_id, name: event_name, store_id: store.id, payload: event_payload, metadata: event_metadata, created_at: event_created_at) }

    before do
      allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(true)
    end

    describe '#handle' do
      context 'with a non-deliverable auth event' do
        let!(:webhook_endpoint) do
          Spree::WebhookEndpoint.create!(
            name: 'Endpoint 2',
            url: 'https://example.com/webhooks/2',
            store: store,
            subscriptions: ['*']
          )
        end
        let(:event_name) { 'admin_user.password_reset_requested' }
        let(:event_payload) { { reset_token: 'secret', email: 'admin@example.com' } }

        it 'never delivers admin credentials, even to wildcard subscriptions' do
          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end

        it 'never delivers them to an endpoint that names the event either' do
          webhook_endpoint.update!(subscriptions: [event_name])

          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end
      end

      context 'with an event carrying a live credential' do
        let!(:webhook_endpoint) do
          Spree::WebhookEndpoint.create!(
            name: 'Endpoint 3',
            url: 'https://example.com/webhooks/3',
            store: store,
            subscriptions: ['customer.password_reset_requested']
          )
        end
        let(:event_name) { 'customer.password_reset_requested' }
        let(:event_payload) { { reset_token: 'live-token', email: 'customer@example.com' } }

        # A wildcard is set up by whoever holds the webhooks permission; the
        # reset token reaches only an endpoint that names the event.
        it 'is not delivered to a wildcard subscription' do
          webhook_endpoint.update!(subscriptions: ['*'])

          expect { described_class.new.handle(event) }.not_to change(Spree::WebhookDelivery, :count)
        end

        it 'keeps the token out of the persisted delivery log' do
          described_class.new.handle(event)

          payload = Spree::WebhookDelivery.last.reload.payload
          expect(payload['data']['reset_token']).to eq(Spree::WebhookPayloadRedaction::REDACTION_PLACEHOLDER)
          expect(payload['data']['email']).to eq('customer@example.com')
        end

        it 'still hands the live token to the delivery job' do
          described_class.new.handle(event)

          delivery = Spree::WebhookDelivery.last
          expect(Spree::WebhookDeliveryJob).to have_been_enqueued.with(delivery.id, payload_secrets: anything)

          # The secrets handed to the job must restore the payload the endpoint expects.
          secrets = enqueued_jobs.last['arguments'].last.symbolize_keys[:payload_secrets]
          delivery.payload_secrets = secrets
          expect(delivery.deliverable_payload['data']['reset_token']).to eq('live-token')
        end
      end

      context 'when webhooks are enabled' do
        it 'creates a webhook delivery record' do
          expect {
            described_class.new.handle(event)
          }.to change(Spree::WebhookDelivery, :count).by(1)
        end

        it 'queues a webhook delivery job' do
          expect {
            described_class.new.handle(event)
          }.to have_enqueued_job(Spree::WebhookDeliveryJob)
        end

        it 'creates delivery with correct attributes' do
          described_class.new.handle(event)

          delivery = Spree::WebhookDelivery.last
          expect(delivery.event_name).to eq(event_name)
          expect(delivery.url).to eq(webhook_endpoint.url)
          expect(delivery.webhook_endpoint).to eq(webhook_endpoint)

          delivery.reload
          expect(delivery.payload).to include(
            'id' => event_id,
            'name' => event_name,
            'data' => event_payload.stringify_keys,
            'metadata' => event_metadata.stringify_keys
          )
          expect(delivery.payload['created_at']).to eq(event_created_at.iso8601)
        end
      end

      context 'when webhooks are disabled' do
        before do
          allow(Spree::Api::Config).to receive(:webhooks_enabled).and_return(false)
        end

        it 'does not create a webhook delivery' do
          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end

        it 'does not queue a job' do
          expect {
            described_class.new.handle(event)
          }.not_to have_enqueued_job(Spree::WebhookDeliveryJob)
        end
      end

      context 'when endpoint is not subscribed to event' do
        let(:event_name) { 'product.created' }

        it 'does not create a webhook delivery' do
          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end
      end

      # Another request narrows the endpoint (and may repoint it) after the
      # event matched its old subscriptions.
      context 'when the subscriptions change after the event matched' do
        before do
          allow_any_instance_of(Spree::WebhookEndpoint).to receive(:lock!).and_wrap_original do |original, *args|
            Spree::WebhookEndpoint.where(id: webhook_endpoint.id).update_all(subscriptions: %w[webhook.test])
            original.call(*args)
          end
        end

        it 'does not create a webhook delivery' do
          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end
      end

      context 'when endpoint is inactive' do
        before { webhook_endpoint.update!(active: false) }

        it 'does not create a webhook delivery' do
          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end
      end

      context 'with multiple endpoints' do
        let!(:second_endpoint) do
          Spree::WebhookEndpoint.create!(
            name: 'Endpoint 4',
            url: 'https://example.com/webhooks/4',
            store: store,
            subscriptions: ['order.created']
          )
        end
        let!(:other_event_endpoint) do
          Spree::WebhookEndpoint.create!(
            name: 'Endpoint 5',
            url: 'https://example.com/webhooks/5',
            store: store,
            subscriptions: ['product.created']
          )
        end

        it 'creates deliveries for all subscribed endpoints' do
          expect {
            described_class.new.handle(event)
          }.to change(Spree::WebhookDelivery, :count).by(2)
        end

        it 'queues jobs for each endpoint' do
          expect {
            described_class.new.handle(event)
          }.to have_enqueued_job(Spree::WebhookDeliveryJob).exactly(:twice)
        end
      end

      context 'with wildcard subscription' do
        let!(:wildcard_endpoint) { Spree::WebhookEndpoint.create!(name: 'All events', url: 'https://example.com/webhooks/all', store: store, subscriptions: ['*']) }

        it 'creates delivery for any event' do
          random_event = double('Event', id: SecureRandom.uuid, name: 'random.event', store_id: store.id, payload: {}, metadata: {}, created_at: event_created_at)

          expect {
            described_class.new.handle(random_event)
          }.to change(wildcard_endpoint.webhook_deliveries, :count).by(1)
        end
      end

      context 'with pattern subscription' do
        let!(:pattern_endpoint) do
          Spree::WebhookEndpoint.create!(
            name: 'Endpoint 6',
            url: 'https://example.com/webhooks/6',
            store: store,
            subscriptions: ['order.*']
          )
        end
        let(:event_name) { 'order.placed' }

        it 'creates delivery for matching pattern events' do
          expect {
            described_class.new.handle(event)
          }.to change(pattern_endpoint.webhook_deliveries, :count).by(1)
        end
      end

      context 'with store isolation' do
        let(:other_store) { spree_stores(:other) }
        let!(:other_store_endpoint) do
          Spree::WebhookEndpoint.create!(
            name: 'Endpoint 7',
            url: 'https://example.com/webhooks/7',
            store: other_store,
            subscriptions: ['order.created']
          )
        end

        it 'only creates deliveries for endpoints in the event store' do
          expect {
            described_class.new.handle(event)
          }.to change(webhook_endpoint.webhook_deliveries, :count).by(1)
            .and change(other_store_endpoint.webhook_deliveries, :count).by(0)
        end

        it 'does not create deliveries for other store endpoints' do
          described_class.new.handle(event)

          expect(other_store_endpoint.webhook_deliveries.count).to eq(0)
        end

        context 'when event has different store_id' do
          let(:event) { double('Event', id: event_id, name: event_name, store_id: other_store.id, payload: event_payload, metadata: event_metadata, created_at: event_created_at) }

          it 'creates deliveries for endpoints matching the event store_id' do
            expect {
              described_class.new.handle(event)
            }.to change(other_store_endpoint.webhook_deliveries, :count).by(1)
              .and change(webhook_endpoint.webhook_deliveries, :count).by(0)
          end
        end

        context 'when event has no store_id' do
          let(:event) { double('Event', id: event_id, name: event_name, store_id: nil, payload: event_payload, metadata: event_metadata, created_at: event_created_at) }

          it 'does not create any deliveries' do
            expect {
              described_class.new.handle(event)
            }.not_to change(Spree::WebhookDelivery, :count)
          end
        end
      end

      context 'when endpoint is auto-disabled' do
        before { webhook_endpoint.update!(active: false, disabled_at: Time.current, disabled_reason: 'test') }

        it 'does not create a webhook delivery' do
          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end
      end

      context 'deduplication' do
        it 'does not create duplicate deliveries for the same event' do
          described_class.new.handle(event)

          expect {
            described_class.new.handle(event)
          }.not_to change(Spree::WebhookDelivery, :count)
        end

        it 'creates deliveries for different events' do
          described_class.new.handle(event)

          different_event = double('Event', id: SecureRandom.uuid, name: event_name, store_id: store.id, payload: event_payload, metadata: event_metadata, created_at: event_created_at)

          expect {
            described_class.new.handle(different_event)
          }.to change(Spree::WebhookDelivery, :count).by(1)
        end
      end

      context 'when an error occurs' do
        before do
          allow(Spree::WebhookEndpoint).to receive(:active).and_raise(StandardError, 'Database error')
          allow(Rails.logger).to receive(:error)
          allow(Rails.error).to receive(:report)
        end

        it 'logs the error' do
          described_class.new.handle(event)

          expect(Rails.logger).to have_received(:error).with(/Error processing event/)
        end

        it 'reports error to Rails.error' do
          described_class.new.handle(event)

          expect(Rails.error).to have_received(:report).with(an_instance_of(StandardError))
        end

        it 'does not raise the error' do
          expect {
            described_class.new.handle(event)
          }.not_to raise_error
        end
      end
    end
  end
end
