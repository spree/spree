# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::ProductMetricsSubscriber do
  use_record_fixtures

  include ActiveJob::TestHelper

  describe '.subscription_patterns' do
    it 'subscribes to order.placed event' do
      expect(described_class.subscription_patterns).to include('order.placed')
    end
  end

  describe '.event_handlers' do
    it 'routes order.placed to refresh_product_metrics' do
      expect(described_class.event_handlers['order.placed']).to eq(:refresh_product_metrics)
    end
  end

  describe '#refresh_product_metrics' do
    let(:store) { @default_store }
    let(:product_1) { spree_products(:shirt) }
    let(:product_2) { spree_products(:cap) }
    let(:subscriber) { described_class.new }

    let(:order) do
      spree_orders(:placed).tap do |o|
        o.line_items.first.update!(product: product_1, variant: product_1.default_variant)
        Spree::LineItem.create!(order: o, variant: product_2.default_variant, quantity: 1, price: 10)
      end
    end

    let(:event) do
      Spree::Event.new(
        name: 'order.placed',
        payload: { 'id' => order.id, 'store_id' => store.id }
      )
    end

    it 'enqueues refresh jobs for all products in the order' do
      expect {
        subscriber.refresh_product_metrics(event)
      }.to have_enqueued_job(Spree::Products::RefreshMetricsJob).exactly(2).times
    end

    it 'enqueues jobs with correct arguments' do
      subscriber.refresh_product_metrics(event)

      expect(Spree::Products::RefreshMetricsJob).to have_been_enqueued.with(product_1.id)
      expect(Spree::Products::RefreshMetricsJob).to have_been_enqueued.with(product_2.id)
    end

    context 'when order_id is missing' do
      let(:event) do
        Spree::Event.new(
          name: 'order.placed',
          payload: { 'store_id' => store.id }
        )
      end

      it 'does not enqueue any jobs' do
        expect {
          subscriber.refresh_product_metrics(event)
        }.not_to have_enqueued_job(Spree::Products::RefreshMetricsJob)
      end
    end

    context 'when order does not exist' do
      let(:event) do
        Spree::Event.new(
          name: 'order.placed',
          payload: { 'id' => 'non-existent-id', 'store_id' => store.id }
        )
      end

      it 'does not enqueue any jobs' do
        expect {
          subscriber.refresh_product_metrics(event)
        }.not_to have_enqueued_job(Spree::Products::RefreshMetricsJob)
      end
    end

    context 'when order has no line items' do
      let(:order_without_items) { spree_orders(:empty).tap { |order| order.update!(completed_at: Time.current) } }

      let(:event) do
        Spree::Event.new(
          name: 'order.placed',
          payload: { 'id' => order_without_items.id, 'store_id' => store.id }
        )
      end

      it 'does not enqueue any jobs' do
        expect {
          subscriber.refresh_product_metrics(event)
        }.not_to have_enqueued_job(Spree::Products::RefreshMetricsJob)
      end
    end

    context 'when order has duplicate products' do
      let(:order_with_duplicates) do
        spree_orders(:other_placed).tap do |o|
          o.line_items.first.update!(product: product_1, variant: product_1.default_variant)
          Spree::LineItem.create!(order: o, variant: product_1.default_variant, quantity: 1, price: 10)
        end
      end

      let(:event) do
        Spree::Event.new(
          name: 'order.placed',
          payload: { 'id' => order_with_duplicates.id, 'store_id' => store.id }
        )
      end

      it 'only enqueues one job per unique product' do
        expect {
          subscriber.refresh_product_metrics(event)
        }.to have_enqueued_job(Spree::Products::RefreshMetricsJob).exactly(1).times
      end
    end
  end
end
