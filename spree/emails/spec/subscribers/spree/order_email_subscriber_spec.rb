# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::OrderEmailSubscriber do
  use_record_fixtures

  let(:store) do
    Spree::Store.create!(
      name: 'Other Store 1',
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      new_order_notifications_email: 'store-owner@example.com'
    )
  end
  let(:order) do
    spree_orders(:placed).tap do |order|
      order.update_columns(store_id: store.id, channel_id: store.default_channel.id, market_id: store.default_market.id)
    end
  end
  let(:buyer) { Spree.customer_class.create!(store: store, email: 'buyer@example.com', password: 'secret123') }
  let(:subscriber) { described_class.new }

  def mock_event(order, metadata = {})
    double('Event', payload: { 'id' => order.prefixed_id }, metadata: metadata.transform_keys(&:to_s), actor: nil)
  end

  before do
    store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: true))
  end

  describe 'order.completed event' do
    it 'sends confirmation email' do
      expect(Spree::OrderMailer).to receive(:confirm_email).with(order.id).and_return(double(deliver_later: true))
      allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true))

      subscriber.send(:send_confirmation_email, mock_event(order))
    end

    it 'marks confirmation as delivered' do
      allow(Spree::OrderMailer).to receive(:confirm_email).and_return(double(deliver_later: true))
      allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true))

      expect { subscriber.send(:send_confirmation_email, mock_event(order)) }.to change { order.reload.confirmation_delivered }.from(false).to(true)
    end

    it 'sends store owner notification email' do
      allow(Spree::OrderMailer).to receive(:confirm_email).and_return(double(deliver_later: true))
      expect(Spree::OrderMailer).to receive(:store_owner_notification_email).with(order.id).and_return(double(deliver_later: true))

      subscriber.send(:send_confirmation_email, mock_event(order))
    end

    it 'marks store owner notification as delivered' do
      allow(Spree::OrderMailer).to receive(:confirm_email).and_return(double(deliver_later: true))
      allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true))

      order.update_column(:store_owner_notification_delivered, false)
      expect { subscriber.send(:send_confirmation_email, mock_event(order)) }.to change { order.reload.store_owner_notification_delivered }.from(false).to(true)
    end

    context 'when confirmation already delivered' do
      before { order.update_column(:confirmation_delivered, true) }

      it 'does not send confirmation email again' do
        expect(Spree::OrderMailer).not_to receive(:confirm_email)

        subscriber.send(:send_confirmation_email, mock_event(order))
      end
    end

    context 'when store does not prefer transactional emails' do
      before do
        store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: false))
      end

      it 'does not send confirmation email' do
        expect(Spree::OrderMailer).not_to receive(:confirm_email)
        allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true))

        subscriber.send(:send_confirmation_email, mock_event(order))
      end

      it 'still sends store owner notification email' do
        expect(Spree::OrderMailer).to receive(:store_owner_notification_email).with(order.id).and_return(double(deliver_later: true))

        subscriber.send(:send_confirmation_email, mock_event(order))
      end
    end

    context 'when store owner notification email is blank' do
      before { store.update!(new_order_notifications_email: nil) }

      it 'does not send store owner notification email' do
        allow(Spree::OrderMailer).to receive(:confirm_email).and_return(double(deliver_later: true))
        expect(Spree::OrderMailer).not_to receive(:store_owner_notification_email)

        subscriber.send(:send_confirmation_email, mock_event(order))
      end
    end

    context 'when order not found' do
      it 'does not raise an error' do
        order.destroy

        expect { subscriber.send(:send_confirmation_email, mock_event(order)) }.not_to raise_error
      end
    end

    context 'when notify_customer is false in metadata' do
      before { allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true)) }

      it 'does not send confirmation email' do
        expect(Spree::OrderMailer).not_to receive(:confirm_email)

        subscriber.send(:send_confirmation_email, mock_event(order, notify_customer: false))
      end

      it 'still sends store owner notification email' do
        expect(Spree::OrderMailer).to receive(:store_owner_notification_email).with(order.id)

        subscriber.send(:send_confirmation_email, mock_event(order, notify_customer: false))
      end

      it 'does not mark confirmation as delivered' do
        expect {
          subscriber.send(:send_confirmation_email, mock_event(order, notify_customer: false))
        }.not_to change { order.reload.confirmation_delivered }
      end
    end

    context 'when notify_customer is true in metadata' do
      it 'sends confirmation email' do
        expect(Spree::OrderMailer).to receive(:confirm_email).with(order.id).and_return(double(deliver_later: true))
        allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true))

        subscriber.send(:send_confirmation_email, mock_event(order, notify_customer: true))
      end
    end

    context 'when notify_customer is absent from metadata' do
      it 'sends confirmation email (default behavior)' do
        expect(Spree::OrderMailer).to receive(:confirm_email).with(order.id).and_return(double(deliver_later: true))
        allow(Spree::OrderMailer).to receive(:store_owner_notification_email).and_return(double(deliver_later: true))

        subscriber.send(:send_confirmation_email, mock_event(order))
      end
    end
  end

  describe 'the store owner on a divided checkout' do
    let(:group) do
      Spree::OrderGroup.create!(
        customer: buyer,
        currency: 'USD',
        email: 'buyer@example.com',
        store: store
      )
    end
    let(:order) do
      spree_orders(:placed).tap do |order|
        order.update_columns(store_id: store.id, channel_id: store.default_channel.id, market_id: store.default_market.id, order_group_id: group.id)
      end
    end

    # Each child publishes its own order.placed, so without this the operator
    # hears about one purchase once per seller. The group's own notification
    # covers it.
    it 'is left to the group rather than told per child' do
      allow(Spree::OrderMailer).to receive(:confirm_email).and_return(double(deliver_later: true))

      expect(Spree::OrderMailer).not_to receive(:store_owner_notification_email)

      subscriber.send(:send_confirmation_email, mock_event(order))
    end
  end

  describe 'order.resend_confirmation_email event' do
    it 'sends the order confirmation again, marked as a re-send' do
      expect { subscriber.send(:resend_confirmation_email, mock_event(order)) }.
        to have_enqueued_mail(Spree::OrderMailer, :confirm_email).with(params: { sent_by: {} }, args: [order.id, true])
    end

    describe 'through the registered subscribers', events: true do
      let(:admin) { spree_admin_users(:admin) }

      before { order }

      it 'records the resend on the order’s timeline, naming who asked for it' do
        Spree::Current.actor = admin
        perform_enqueued_jobs { order.publish_event('order.resend_confirmation_email') }

        expect(order.activities.where(category: 'emails').sole).
          to have_attributes(kind: 'order.confirmation_sent', actor: admin, details: { 'resend' => true })
      end

      it 'still sends the resend, naming no one, when who asked for it was deleted before it went' do
        sent_by = { 'actor_id' => admin.prefixed_id, 'actor_type' => admin.actor_kind }
        subscriber.send(:resend_confirmation_email, mock_event(order, sent_by))
        Spree.admin_user_class.where(id: admin.id).delete_all

        expect { perform_enqueued_jobs }.to change { ActionMailer::Base.deliveries.count }.by(1)
        expect(order.activities.where(category: 'emails').sole).
          to have_attributes(kind: 'order.confirmation_sent', actor: nil, details: { 'resend' => true })
      end

      it 'records nothing when the store does not send the email' do
        store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: false))
        perform_enqueued_jobs { order.publish_event('order.resend_confirmation_email') }

        expect(order.activities.where(category: 'emails')).to be_empty
      end

      context 'when the order came out of a split checkout' do
        let(:group) do
          Spree::OrderGroup.create!(
            customer: buyer,
            currency: 'USD',
            email: 'buyer@example.com',
            store: store
          )
        end
        let(:order) do
          spree_orders(:placed).tap do |order|
            order.update_columns(
              store_id: store.id, channel_id: store.default_channel.id, market_id: store.default_market.id,
              order_group_id: group.id
            )
          end
        end

        it 'records the purchase’s resend on the order, naming who asked for it' do
          Spree::Current.actor = admin
          perform_enqueued_jobs { order.publish_event('order.resend_confirmation_email') }

          expect(order.activities.where(category: 'emails').sole).
            to have_attributes(kind: 'order.confirmation_sent', actor: admin, details: { 'resend' => true })
        end
      end
    end

    # An admin resends from an order because an order is what they are looking
    # at, but on a split checkout the document is the purchase's — sending this
    # child's would put back the partial confirmation the group email replaced.
    context 'when the order came out of a split checkout' do
      let(:group) do
        Spree::OrderGroup.create!(
          customer: buyer,
          currency: 'USD',
          email: 'buyer@example.com',
          store: store
        )
      end
      let(:order) do
        spree_orders(:placed).tap do |order|
          order.update_columns(store_id: store.id, channel_id: store.default_channel.id, market_id: store.default_market.id, order_group_id: group.id)
        end
      end

      it 'hands the re-send to the purchase' do
        expect(Spree::OrderMailer).not_to receive(:confirm_email)
        expect_any_instance_of(Spree::OrderGroup).to receive(:publish_event).
          with('order_group.resend_confirmation_email')

        subscriber.send(:resend_confirmation_email, mock_event(order))
      end
    end
  end

  describe 'order.canceled event' do
    it 'sends cancel email' do
      expect(Spree::OrderMailer).to receive(:cancel_email).with(order.id).and_return(double(deliver_later: true))

      subscriber.send(:send_cancel_email, mock_event(order))
    end

    context 'when store does not prefer transactional emails' do
      before do
        store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: false))
      end

      it 'does not send cancel email' do
        expect(Spree::OrderMailer).not_to receive(:cancel_email)

        subscriber.send(:send_cancel_email, mock_event(order))
      end

      it 'does not send cancel email even when notify_customer is true in metadata' do
        expect(Spree::OrderMailer).not_to receive(:cancel_email)

        subscriber.send(:send_cancel_email, mock_event(order, notify_customer: true))
      end
    end

    context 'when order not found' do
      it 'does not raise an error' do
        order.destroy

        expect { subscriber.send(:send_cancel_email, mock_event(order)) }.not_to raise_error
      end
    end

    context 'when notify_customer is false in metadata' do
      it 'does not send cancel email' do
        expect(Spree::OrderMailer).not_to receive(:cancel_email)

        subscriber.send(:send_cancel_email, mock_event(order, notify_customer: false))
      end
    end

    context 'when notify_customer is true in metadata' do
      it 'sends cancel email' do
        expect(Spree::OrderMailer).to receive(:cancel_email).with(order.id).and_return(double(deliver_later: true))

        subscriber.send(:send_cancel_email, mock_event(order, notify_customer: true))
      end
    end
  end
end
