# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::DigitalAssetEmailSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:line_item) { order.line_items.first }
  let(:subscriber) { described_class.new }

  def mock_event(order)
    double('Event', payload: { 'id' => order.prefixed_id }, metadata: {})
  end

  before do
    store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: true))
  end

  context 'when the order has downloads' do
    before do
      digital_asset = Spree::DigitalAsset.create!(attachment: attachable_fixture('thinking-cat.jpg'), variant: line_item.variant)
      Spree::DigitalLink.create!(digital_asset: digital_asset, line_item: line_item)
    end

    it 'sends the files-ready email on order.placed' do
      expect(Spree::DigitalAssetMailer).to receive(:files_ready_email).
        with(order.id, false).and_return(double(deliver_later: true))

      subscriber.send(:send_files_ready_email, mock_event(order))
    end

    it 'marks a resend as such so the subject says so' do
      expect { subscriber.send(:resend_files_ready_email, mock_event(order)) }.
        to have_enqueued_mail(Spree::DigitalAssetMailer, :files_ready_email).with(params: { sent_by: {} }, args: [order.id, true])
    end

    it 'stays quiet when the store suppresses consumer emails' do
      store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: false))
      expect(Spree::DigitalAssetMailer).not_to receive(:files_ready_email)

      subscriber.send(:send_files_ready_email, mock_event(order))
    end
  end

  context 'when the order has no downloads' do
    it 'sends nothing' do
      expect(Spree::DigitalAssetMailer).not_to receive(:files_ready_email)

      subscriber.send(:send_files_ready_email, mock_event(order))
    end
  end

  describe 'through the registered subscribers', events: true do
    before do
      digital_asset = Spree::DigitalAsset.create!(attachment: attachable_fixture('thinking-cat.jpg'), variant: line_item.variant)
      Spree::DigitalLink.create!(digital_asset: digital_asset, line_item: line_item)
    end

    it 'sends the files-ready email when the links are resent' do
      perform_enqueued_jobs do
        expect { order.publish_event('order.resend_digital_links_email') }.
          to change { ActionMailer::Base.deliveries.count }.by(1)
      end

      expect(ActionMailer::Base.deliveries.last.to).to eq([order.email])
    end

    it 'records the resend on the order’s timeline, naming who asked for it' do
      admin = spree_admin_users(:admin)
      Spree::Current.actor = admin
      perform_enqueued_jobs { order.publish_event('order.resend_digital_links_email') }

      expect(order.activities.where(category: 'emails').sole).
        to have_attributes(kind: 'order.digital_links_sent', actor: admin, details: { 'resend' => true })
    end
  end
end
