# frozen_string_literal: true

require 'spec_helper'

describe Spree::WebhookEndpoint, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  def create_disabled_endpoint
    described_class.create!(
      name: 'Disabled',
      url: 'https://example.com/webhooks/disabled',
      store: store,
      active: false,
      disabled_at: Time.current,
      disabled_reason: 'Automatically disabled after repeated delivery failures'
    )
  end

  let(:webhook_endpoint) { Spree::WebhookEndpoint.new(name: 'Endpoint 1', url: 'https://example.com/webhooks/1', store: store) }

  describe 'validations' do
    describe 'subscriptions' do
      it 'accepts event names, segment wildcards and the catch-all' do
        webhook_endpoint.subscriptions = ['*', 'order.placed', 'order.*', '*.created', 'order.line_item.*', 'my_app.Thing-done']
        expect(webhook_endpoint).to be_valid
      end

      it 'rejects anything that is not an event name or a segment wildcard' do
        ['order.(placed|canceled)', 'order.p*', 'order..placed', '.placed', 'order placed', 'order.placed$', "order.\n*"].each do |entry|
          webhook_endpoint.subscriptions = [entry]
          expect(webhook_endpoint).not_to be_valid, "expected #{entry.inspect} to be refused"
          expect(webhook_endpoint.errors.details[:subscriptions]).to include(error: :invalid_pattern, entries: entry.truncate(40))
        end
      end

      it 'caps the length of an entry and the number of entries' do
        webhook_endpoint.subscriptions = ['a' * (described_class::MAX_SUBSCRIPTION_LENGTH + 1)]
        expect(webhook_endpoint).not_to be_valid

        webhook_endpoint.subscriptions = Array.new(described_class::MAX_SUBSCRIPTIONS + 1) { |index| "event_#{index}.created" } + ['order.pl*']
        expect(webhook_endpoint).not_to be_valid
        expect(webhook_endpoint.errors.details[:subscriptions]).to include(
          { error: :too_many, count: described_class::MAX_SUBSCRIPTIONS },
          { error: :invalid_pattern, entries: 'order.pl*' },
        )
      end

      it 'names every rejected entry, not only the first' do
        webhook_endpoint.subscriptions = ['order.placed', 'order.pl*', 'order.(a|b)']
        expect(webhook_endpoint).not_to be_valid
        expect(webhook_endpoint.errors[:subscriptions].first).to include('order.pl*, order.(a|b)')
      end

      it 'accepts only ASCII letters, so the dashboard and the matcher agree' do
        webhook_endpoint.subscriptions = ['order.placeſ']
        expect(webhook_endpoint).not_to be_valid
      end

      it 'strips, drops blanks and deduplicates on assignment' do
        webhook_endpoint.subscriptions = [' order.placed ', '', 'order.placed', nil]
        expect(webhook_endpoint.subscriptions).to eq(['order.placed'])
      end

      it 'stores an empty list when none is given' do
        endpoint = described_class.create!(store: store, url: 'https://example.com/webhooks/unassigned')
        expect(endpoint.reload.subscriptions).to eq([])

        endpoint.update!(subscriptions: nil)
        expect(endpoint.reload.subscriptions).to eq([])
      end
    end

    describe 'url format' do
      it 'accepts valid https urls' do
        webhook_endpoint.url = 'https://example.com/webhooks'
        expect(webhook_endpoint).to be_valid
      end

      it 'accepts valid http urls' do
        webhook_endpoint.url = 'http://example.com/webhooks'
        expect(webhook_endpoint).to be_valid
      end

      it 'rejects invalid urls' do
        webhook_endpoint.url = 'not-a-url'
        expect(webhook_endpoint).not_to be_valid
        expect(webhook_endpoint.errors[:url]).to be_present
      end

      it 'rejects ftp urls' do
        webhook_endpoint.url = 'ftp://example.com/webhooks'
        expect(webhook_endpoint).not_to be_valid
      end

      it 'rejects another scheme that only contains an http address' do
        webhook_endpoint.url = 'javascript:alert(1)//https://example.com/webhooks'
        expect(webhook_endpoint).not_to be_valid
      end

      # The check that came before accepted more than this one does.
      it 'still disables an endpoint whose stored url it would refuse' do
        webhook_endpoint.save!
        webhook_endpoint.update_column(:url, 'https://example.com/webhooks?tag=a|b')

        expect { webhook_endpoint.reload.disable!(notify: false) }.not_to raise_error
        expect(webhook_endpoint).not_to be_active
      end

      # A resolver answers nothing for these spellings, so each must be read
      # as the address it is.
      %w[http://[::1]/hook http://2130706433/hook http://0x7f000001/hook http://127.1/hook].each do |literal|
        it "rejects the loopback address written as #{literal}" do
          webhook_endpoint.url = literal
          expect(webhook_endpoint).not_to be_valid
          expect(webhook_endpoint.errors[:url]).to include('must not point to an internal or private network address')
        end
      end

      it 'rejects urls resolving to private IPs' do
        allow(Resolv).to receive(:getaddresses).with('internal.example.com').and_return(['127.0.0.1'])
        webhook_endpoint.url = 'https://internal.example.com/webhooks'
        expect(webhook_endpoint).not_to be_valid
        expect(webhook_endpoint.errors[:url]).to include('must not point to an internal or private network address')
      end

      context 'with allowed internal hosts configured' do
        before do
          stub_const('Spree::Api::Config', double(webhooks_allowed_internal_hosts: ['storefront.internal', '.svc.cluster.local']))
          allow(Resolv).to receive(:getaddresses).and_return(['10.43.0.15'])
        end

        it 'accepts an exactly matching host' do
          webhook_endpoint.url = 'http://storefront.internal/api/webhooks/spree'
          expect(webhook_endpoint).to be_valid
        end

        it 'matches hosts case-insensitively' do
          webhook_endpoint.url = 'http://Storefront.Internal/api/webhooks/spree'
          expect(webhook_endpoint).to be_valid
        end

        it 'accepts a host under a leading-dot suffix' do
          webhook_endpoint.url = 'http://storefront.shop.svc.cluster.local/api/webhooks/spree'
          expect(webhook_endpoint).to be_valid
        end

        it 'matches an IPv6 address without its URL brackets' do
          stub_const('Spree::Api::Config', double(webhooks_allowed_internal_hosts: ['::1']))
          webhook_endpoint.url = 'http://[::1]/api/webhooks/spree'
          expect(webhook_endpoint).to be_valid
        end

        it 'rejects a host that only ends with the suffix text' do
          webhook_endpoint.url = 'http://evil-svc.cluster.local/api/webhooks/spree'
          expect(webhook_endpoint).not_to be_valid
          expect(webhook_endpoint.errors[:url]).to include('must not point to an internal or private network address')
        end

        it 'still rejects a private host that is not allowed' do
          webhook_endpoint.url = 'http://other.internal/api/webhooks/spree'
          expect(webhook_endpoint).not_to be_valid
          expect(webhook_endpoint.errors[:url]).to include('must not point to an internal or private network address')
        end
      end
    end
  end

  describe 'callbacks' do
    describe 'before_create :generate_secret_key' do
      it 'generates a secret key on create' do
        endpoint = Spree::WebhookEndpoint.new(
          name: 'Endpoint 5',
          url: 'https://example.com/webhooks/5',
          store: store,
          secret_key: nil
        )
        endpoint.save!
        expect(endpoint.secret_key).to be_present
        expect(endpoint.secret_key.length).to eq(64)
      end

      it 'does not overwrite existing secret key' do
        endpoint = Spree::WebhookEndpoint.new(
          name: 'Endpoint 6',
          url: 'https://example.com/webhooks/6',
          store: store,
          secret_key: 'existing_key'
        )
        endpoint.save!
        expect(endpoint.secret_key).to eq('existing_key')
      end
    end

    describe 'before_save :clear_disabled_state_when_reactivated' do
      let(:endpoint) do
        Spree::WebhookEndpoint.create!(
          name: 'Endpoint 7',
          url: 'https://example.com/webhooks/7',
          store: store,
          active: false,
          disabled_at: 1.hour.ago,
          disabled_reason: 'too many failures'
        )
      end

      it 'clears disabled_at and disabled_reason when activated' do
        endpoint.update!(active: true)
        expect(endpoint.disabled_at).to be_nil
        expect(endpoint.disabled_reason).to be_nil
      end

      it 'rejoins the enabled scope after re-activation' do
        endpoint.update!(active: true)
        expect(described_class.enabled).to include(endpoint)
      end

      it 'leaves disabled bookkeeping alone when active stays false' do
        endpoint.update!(name: 'renamed')
        expect(endpoint.reload.disabled_at).to be_present
        expect(endpoint.disabled_reason).to eq('too many failures')
      end
    end
  end

  describe '#subscribed_to?' do
    context 'with empty subscriptions' do
      let(:endpoint) { Spree::WebhookEndpoint.new(name: 'Endpoint 8', url: 'https://example.com/webhooks/8', subscriptions: []) }

      it 'returns true for any event' do
        expect(endpoint.subscribed_to?('order.created')).to be true
        expect(endpoint.subscribed_to?('product.updated')).to be true
      end
    end

    context 'with wildcard subscription' do
      let(:endpoint) do
        Spree::WebhookEndpoint.new(
          name: 'Endpoint 9',
          url: 'https://example.com/webhooks/9',
          subscriptions: ['*']
        )
      end

      it 'returns true for any event' do
        expect(endpoint.subscribed_to?('order.created')).to be true
        expect(endpoint.subscribed_to?('product.updated')).to be true
      end
    end

    # A password reset token is a live customer credential, so it reaches
    # only an endpoint that names the event.
    context 'with a customer credential event' do
      it 'is not delivered through a wildcard, a pattern or an empty list' do
        [[], ['*'], ['customer.*']].each do |subscriptions|
          endpoint = Spree::WebhookEndpoint.new(
            name: "Endpoint #{SecureRandom.hex(3)}",
            url: "https://example.com/webhooks/#{SecureRandom.hex(3)}",
            subscriptions: subscriptions
          )
          expect(endpoint.subscribed_to?('customer.password_reset_requested')).to be false
        end
      end

      it 'is delivered when named' do
        endpoint = Spree::WebhookEndpoint.new(
          name: 'Endpoint 11',
          url: 'https://example.com/webhooks/11',
          subscriptions: %w[customer.password_reset_requested]
        )

        expect(endpoint.subscribed_to?('customer.password_reset_requested')).to be true
      end
    end

    context 'with specific subscriptions' do
      let(:endpoint) do
        Spree::WebhookEndpoint.new(
          name: 'Endpoint 12',
          url: 'https://example.com/webhooks/12',
          subscriptions: %w[order.created order.placed]
        )
      end

      it 'returns true for subscribed events' do
        expect(endpoint.subscribed_to?('order.created')).to be true
        expect(endpoint.subscribed_to?('order.placed')).to be true
      end

      it 'returns false for non-subscribed events' do
        expect(endpoint.subscribed_to?('order.updated')).to be false
        expect(endpoint.subscribed_to?('product.created')).to be false
      end
    end

    context 'with pattern subscriptions' do
      let(:endpoint) do
        Spree::WebhookEndpoint.new(
          name: 'Endpoint 13',
          url: 'https://example.com/webhooks/13',
          subscriptions: ['order.*']
        )
      end

      it 'matches events that fit the pattern' do
        expect(endpoint.subscribed_to?('order.created')).to be true
        expect(endpoint.subscribed_to?('order.placed')).to be true
        expect(endpoint.subscribed_to?('order.updated')).to be true
      end

      it 'does not match events outside the pattern' do
        expect(endpoint.subscribed_to?('product.created')).to be false
        expect(endpoint.subscribed_to?('shipment.shipped')).to be false
      end
    end

    context 'with a leading wildcard' do
      let(:endpoint) do
        Spree::WebhookEndpoint.new(
          name: 'Endpoint 14',
          url: 'https://example.com/webhooks/14',
          subscriptions: ['*.created']
        )
      end

      it 'matches on the trailing segment' do
        expect(endpoint.subscribed_to?('order.created')).to be true
        expect(endpoint.subscribed_to?('product.created')).to be true
        expect(endpoint.subscribed_to?('order.updated')).to be false
      end
    end
  end

  describe '.permissions_to_receive' do
    subject(:keys) { described_class.permissions_to_receive(subscriptions) }

    context 'with exact event names' do
      let(:subscriptions) { %w[order.placed cart.updated product.created] }

      it 'needs the read permission of each subject' do
        expect(keys).to contain_exactly('read_orders', 'read_products')
      end
    end

    context 'with a credential event' do
      let(:subscriptions) { [' customer.password_reset_requested '] }

      it 'also needs the permission the event names' do
        expect(keys).to contain_exactly('read_customers', 'write_customers')
      end
    end

    context 'with a pattern on one subject' do
      let(:subscriptions) { %w[order.*] }

      it 'needs that subject’s read permission' do
        expect(keys).to eq(%w[read_orders])
      end
    end

    # An undeclared extension event such as `order.custom` still reaches a
    # wildcard-subject endpoint in production, so the pattern needs as much
    # as `*`.
    context 'with a pattern whose subject is a wildcard' do
      let(:subscriptions) { %w[*.custom] }

      it 'needs every subject’s permission and customer access' do
        expect(keys).to match_array(described_class.permissions_to_receive(['*']))
      end
    end

    context 'with payment session events' do
      let(:subscriptions) { %w[payment_session.* payment_setup_session.created] }

      it 'needs the payments permission, as the sessions carry gateway secrets' do
        expect(keys).to eq(%w[read_payments])
      end
    end

    context 'with every event' do
      it 'needs as much for an empty list as for *' do
        expect(described_class.permissions_to_receive([])).to match_array(described_class.permissions_to_receive(['*']))
        expect(described_class.permissions_to_receive(['*'])).to include('read_orders', 'read_customers', 'read_payments')
      end

      it 'does not need the permission of a credential event, which a wildcard never receives' do
        expect(described_class.permissions_to_receive(['*'])).not_to include('write_customers')
      end
    end

    context 'with the test event only' do
      let(:subscriptions) { %w[webhook.test] }

      it { is_expected.to be_empty }
    end
  end

  describe '#subscribed_events' do
    context 'with empty subscriptions' do
      let(:endpoint) do
        Spree::WebhookEndpoint.new(
          name: 'Endpoint 15',
          url: 'https://example.com/webhooks/15',
          subscriptions: []
        )
      end

      it 'returns wildcard' do
        expect(endpoint.subscribed_events).to eq(['*'])
      end
    end

    context 'with specific subscriptions' do
      let(:endpoint) do
        Spree::WebhookEndpoint.new(
          name: 'Endpoint 16',
          url: 'https://example.com/webhooks/16',
          subscriptions: %w[order.created order.placed]
        )
      end

      it 'returns the subscriptions' do
        expect(endpoint.subscribed_events).to eq(%w[order.created order.placed])
      end
    end
  end

  describe 'scopes' do
    let!(:active_endpoint) do
      Spree::WebhookEndpoint.create!(
        name: 'Endpoint 17',
        url: 'https://example.com/webhooks/17',
        store: store,
        active: true
      )
    end
    let!(:inactive_endpoint) { Spree::WebhookEndpoint.create!(name: 'Inactive', url: 'https://example.com/webhooks/inactive', store: store, active: false) }
    let!(:disabled_endpoint) { create_disabled_endpoint }

    describe '.enabled' do
      it 'returns active endpoints that are not auto-disabled' do
        expect(described_class.enabled).to include(active_endpoint)
        expect(described_class.enabled).not_to include(inactive_endpoint)
        expect(described_class.enabled).not_to include(disabled_endpoint)
      end
    end
  end

  describe '#send_test!' do
    let(:endpoint) { Spree::WebhookEndpoint.create!(name: 'Endpoint 18', url: 'https://example.com/webhooks/18', store: store) }

    before do
      allow_any_instance_of(Spree::WebhookDelivery).to receive(:queue_for_delivery!)
    end

    it 'creates a webhook delivery with test event' do
      expect { endpoint.send_test! }.to change(endpoint.webhook_deliveries, :count).by(1)

      delivery = endpoint.webhook_deliveries.last
      expect(delivery.event_name).to eq('webhook.test')
      expect(delivery.payload['name']).to eq('webhook.test')
      expect(delivery.payload['data']['message']).to be_present
    end

    it 'queues the delivery' do
      expect_any_instance_of(Spree::WebhookDelivery).to receive(:queue_for_delivery!)
      endpoint.send_test!
    end

    it 'returns the delivery' do
      delivery = endpoint.send_test!
      expect(delivery).to be_a(Spree::WebhookDelivery)
      expect(delivery).to be_persisted
    end
  end

  describe '#disable!' do
    let(:endpoint) { Spree::WebhookEndpoint.create!(name: 'Endpoint 19', url: 'https://example.com/webhooks/19', store: store) }
    let(:mail_message) { double('Mail', deliver_later: true) }

    before do
      allow(Spree::WebhookMailer).to receive(:endpoint_disabled).and_return(mail_message)
    end

    it 'deactivates the endpoint with a reason' do
      endpoint.disable!

      expect(endpoint.active).to be false
      expect(endpoint.disabled_reason).to be_present
      expect(endpoint.disabled_at).to be_present
    end

    it 'sends a notification email' do
      endpoint.disable!
      expect(Spree::WebhookMailer).to have_received(:endpoint_disabled).with(endpoint)
      expect(mail_message).to have_received(:deliver_later)
    end

    it 'accepts a custom reason' do
      endpoint.disable!(reason: 'Manual disable')
      expect(endpoint.disabled_reason).to eq('Manual disable')
    end

    it 'skips notification when notify: false' do
      endpoint.disable!(notify: false)
      expect(Spree::WebhookMailer).not_to have_received(:endpoint_disabled)
    end

    it 'reports a notice the queue refuses without raising' do
      allow(mail_message).to receive(:deliver_later).and_return(false)
      allow(Rails.error).to receive(:report)

      endpoint.disable!

      expect(endpoint.reload.disabled_at).to be_present
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(RuntimeError), context: { webhook_endpoint_id: endpoint.id }, source: 'spree.webhooks'
      )
    end

    it 'stays disabled and reports a notice that cannot be queued' do
      error = Errno::ECONNREFUSED.new('queue unreachable')
      allow(mail_message).to receive(:deliver_later).and_raise(error)
      allow(Rails.error).to receive(:report)

      expect { endpoint.disable! }.not_to raise_error

      expect(endpoint.reload.disabled_at).to be_present
      expect(Rails.error).to have_received(:report).with(
        error, context: { webhook_endpoint_id: endpoint.id }, source: 'spree.webhooks'
      )
    end
  end

  describe '#enable!' do
    let(:endpoint) { create_disabled_endpoint }

    it 're-enables the endpoint and clears disable fields' do
      endpoint.enable!

      expect(endpoint.active).to be true
      expect(endpoint.disabled_reason).to be_nil
      expect(endpoint.disabled_at).to be_nil
    end
  end

  describe '#check_auto_disable!' do
    let(:endpoint) { Spree::WebhookEndpoint.create!(name: 'Endpoint 20', url: 'https://example.com/webhooks/20', store: store) }
    let(:mail_message) { double('Mail', deliver_later: true) }

    before do
      allow(Spree::WebhookMailer).to receive(:endpoint_disabled).and_return(mail_message)
    end

    context 'when consecutive failures reach threshold' do
      before do
        Spree::WebhookEndpoint::AUTO_DISABLE_THRESHOLD.times do
          Spree::WebhookDelivery.create!(
            event_name: 'order.created',
            payload: { event: 'order.created', data: { id: 1 } },
            response_code: 500,
            execution_time: 200,
            success: false,
            delivered_at: Time.current,
            webhook_endpoint: endpoint
          )
        end
      end

      it 'disables the endpoint' do
        endpoint.check_auto_disable!

        expect(endpoint.reload.active).to be false
        expect(endpoint.disabled_at).to be_present
      end
    end

    def fail_until_threshold
      described_class::AUTO_DISABLE_THRESHOLD.times do
        endpoint.webhook_deliveries.create!(
          event_name: 'order.created', payload: { event: 'order.created' }, response_code: 500, success: false, delivered_at: Time.current
        )
      end
    end

    context 'when the endpoint is switched back on after failing' do
      it 'starts the count again' do
        fail_until_threshold
        endpoint.check_auto_disable!
        endpoint.enable!

        endpoint.check_auto_disable!

        expect(endpoint.reload.active).to be true
      end
    end

    context 'when the endpoint is only renamed' do
      it 'keeps the count' do
        fail_until_threshold
        endpoint.update!(name: 'Renamed')

        endpoint.check_auto_disable!

        expect(endpoint.reload.active).to be false
      end
    end

    context 'when a delivery queued before a change succeeds after it' do
      it 'counts as a success of the endpoint as it is now' do
        queued = endpoint.webhook_deliveries.create!(event_name: 'order.created', payload: { event: 'order.created' })
        endpoint.renew_secret_key!
        fail_now = -> { described_class.find(endpoint.id).send_test!.complete!(response_code: 500, execution_time: 1) }
        allow_any_instance_of(Spree::WebhookDelivery).to receive(:queue_for_delivery!)

        (described_class::AUTO_DISABLE_THRESHOLD - 1).times { fail_now.call }
        Spree::WebhookDelivery.find(queued.id).complete!(response_code: 200, execution_time: 1)
        fail_now.call

        expect(endpoint.reload.active).to be true
      end
    end

    context 'when the failures came before the endpoint last changed' do
      it 'does not disable the endpoint' do
        stale = described_class.find(endpoint.id)
        fail_until_threshold
        endpoint.renew_secret_key!

        stale.check_auto_disable!

        expect(endpoint.reload.active).to be true
      end
    end

    context 'when failures are below threshold' do
      before do
        (Spree::WebhookEndpoint::AUTO_DISABLE_THRESHOLD - 1).times do
          Spree::WebhookDelivery.create!(
            event_name: 'order.created',
            payload: { event: 'order.created', data: { id: 1 } },
            response_code: 500,
            execution_time: 200,
            success: false,
            delivered_at: Time.current,
            webhook_endpoint: endpoint
          )
        end
      end

      it 'does not disable the endpoint' do
        endpoint.check_auto_disable!
        expect(endpoint.reload.active).to be true
      end
    end

    context 'when a success is interspersed among failures' do
      before do
        # Create failures, then a success, then more failures
        8.times do
          Spree::WebhookDelivery.create!(
            event_name: 'order.created',
            payload: { event: 'order.created', data: { id: 1 } },
            response_code: 500,
            execution_time: 200,
            success: false,
            delivered_at: Time.current,
            webhook_endpoint: endpoint
          )
        end
        Spree::WebhookDelivery.create!(
          event_name: 'order.created',
          payload: { event: 'order.created', data: { id: 1 } },
          response_code: 200,
          execution_time: 150,
          success: true,
          delivered_at: Time.current,
          webhook_endpoint: endpoint
        )
        7.times do
          Spree::WebhookDelivery.create!(
            event_name: 'order.created',
            payload: { event: 'order.created', data: { id: 1 } },
            response_code: 500,
            execution_time: 200,
            success: false,
            delivered_at: Time.current,
            webhook_endpoint: endpoint
          )
        end
      end

      it 'does not disable (consecutive count resets at success)' do
        endpoint.check_auto_disable!
        expect(endpoint.reload.active).to be true
      end
    end

    context 'when already auto-disabled' do
      let(:endpoint) { create_disabled_endpoint }

      it 'does nothing' do
        expect { endpoint.check_auto_disable! }.not_to change { endpoint.reload.disabled_at }
      end
    end
  end
end
