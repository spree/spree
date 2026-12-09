# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Events::SubscriberJob do
  let(:store) { @default_store }
  let(:received) { [] }
  let(:subscriber_class) do
    events = received
    Class.new(Spree::Subscriber) do
      def self.name = 'SubscriberJobSpecSubscriber'

      define_method(:handle) { |event| events << event }
    end
  end

  before { stub_const('SubscriberJobSpecSubscriber', subscriber_class) }

  def enqueue(event)
    described_class.perform_later('SubscriberJobSpecSubscriber', event.to_h)
  end

  context 'with an event carrying a live credential' do
    let(:event) do
      Spree::Event.new(name: 'customer.password_reset_requested', store_id: store.id,
                       payload: { 'email' => 'customer@example.com', 'reset_token' => 'live-token' })
    end

    it 'keeps the payload encrypted while the job waits in the queue' do
      enqueue(event)

      arguments = enqueued_jobs.last['arguments'].to_json
      expect(arguments).not_to include('live-token')
      expect(arguments).not_to include('customer@example.com')
    end

    it 'hands the subscriber the full payload' do
      perform_enqueued_jobs { enqueue(event) }

      expect(received.first.payload).to eq('email' => 'customer@example.com', 'reset_token' => 'live-token')
      expect(received.first.name).to eq('customer.password_reset_requested')
    end
  end

  context 'with an event carrying no credential' do
    let(:event) do
      Spree::Event.new(name: 'product.updated', store_id: store.id, payload: { 'id' => 'prod_1', 'name' => 'Shirt' })
    end

    it 'leaves the payload readable in the queue' do
      enqueue(event)

      expect(enqueued_jobs.last['arguments'].to_json).to include('Shirt')
    end

    it 'hands the subscriber the full payload' do
      perform_enqueued_jobs { enqueue(event) }

      expect(received.first.payload).to eq('id' => 'prod_1', 'name' => 'Shirt')
    end
  end

  it 'still runs a job enqueued with a plain payload before this change' do
    described_class.perform_now('SubscriberJobSpecSubscriber',
                                'name' => 'customer.password_reset_requested', 'store_id' => store.id,
                                'payload' => { 'reset_token' => 'live-token' })

    expect(received.first.payload).to eq('reset_token' => 'live-token')
  end
end
