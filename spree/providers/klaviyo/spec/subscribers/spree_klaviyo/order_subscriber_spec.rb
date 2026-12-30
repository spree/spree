require 'spec_helper'

RSpec.describe SpreeKlaviyo::OrderSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed_pair) }

  def handle(name, record, metadata: {})
    described_class.new.call(spree_event(name, { id: record.prefixed_id }, metadata: metadata))
  end

  # A split checkout: one order per seller.
  def split_purchase(cart: nil)
    group = Spree::OrderGroup.create!(store: store, customer: spree_customers(:jane), currency: 'USD', cart: cart)
    { other_placed: :northwind, third_placed: :lakeside }.each do |order, seller|
      spree_orders(order).update!(order_group: group, seller: spree_sellers(seller), customer: group.customer)
    end
    group
  end

  context 'with an active Klaviyo integration' do
    # Activation calls Klaviyo, so an active integration is saved as inactive
    # and switched on without the connection check.
    let!(:integration) do
      Spree::Integrations::Klaviyo.create!(
        preferred_klaviyo_private_api_key: 'pk_test_key',
        preferred_default_newsletter_list_id: 'LIST01',
        store: store
      ).tap { |record| record.update_column(:active, true) }
    end

    describe 'order.placed' do
      it 'imports the profile, sends Placed Order and one Ordered Product per line' do
        expect { handle('order.placed', order) }.
          to have_enqueued_job(SpreeKlaviyo::SyncProfileJob).with(integration, order).
          and have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, order, 'placed_order', notify_customer: true).
          and have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, order.line_items.first, 'ordered_product').
          and have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, order.line_items.second, 'ordered_product')
      end

      it "passes on the staff's choice not to notify the customer" do
        expect { handle('order.placed', order, metadata: { notify_customer: false }) }.
          to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, order, 'placed_order', notify_customer: false)
      end

      it 'sends nothing for a child order of a split checkout' do
        group = split_purchase

        expect { handle('order.placed', group.orders.first) }.not_to enqueue_a_klaviyo_job
      end
    end

    describe 'order_group.completed' do
      let(:cart) { spree_carts(:empty) }
      let(:group) { split_purchase(cart: cart) }

      it "imports the profile from the cart and sends the group's Placed Order and every line" do
        expect { handle('order_group.completed', group) }.
          to have_enqueued_job(SpreeKlaviyo::SyncProfileJob).with(integration, cart).
          and have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, group, 'placed_order', notify_customer: true).
          and have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, group.line_items.first, 'ordered_product').
          and have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, group.line_items.second, 'ordered_product')
      end
    end

    describe 'order.canceled' do
      it 'sends Canceled Order' do
        expect { handle('order.canceled', order, metadata: { notify_customer: false }) }.
          to have_enqueued_job(SpreeKlaviyo::TrackEventJob).with(integration, order, 'canceled_order', notify_customer: false)
      end
    end
  end

  it 'enqueues nothing without an active Klaviyo integration' do
    Spree::Integrations::Klaviyo.create!(
      preferred_klaviyo_private_api_key: 'pk_test_key',
      preferred_default_newsletter_list_id: 'LIST01',
      store: store,
      active: false
    )

    expect { handle('order.placed', order) }.not_to enqueue_a_klaviyo_job
    expect { handle('order.canceled', order) }.not_to enqueue_a_klaviyo_job
  end
end
