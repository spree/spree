# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PaymentCaptureEventSerializer do
  use_record_fixtures

  let(:store) { @default_store }

  def create_capture_event(**attributes)
    payment = Spree::Payment.create!(
      order: spree_orders(:placed), payment_method: spree_payment_methods(:credit_card), source: spree_credit_cards(:ready_to_ship), amount: 45.75
    )
    Spree::PaymentCaptureEvent.create!(payment: payment, amount: 10, **attributes)
  end

  def payload_for(capture_event)
    described_class.new(capture_event, params: { store: store, currency: 'USD' }).to_h
  end

  it 'exposes the status' do
    expect(payload_for(create_capture_event(status: 'requested', transaction_id: 'capture-1'))['status']).to eq('requested')
  end

  it 'reads an empty status as completed' do
    capture_event = create_capture_event(status: 'completed').tap { |event| event.update_column(:status, nil) }

    expect(payload_for(capture_event.reload)['status']).to eq('completed')
  end
end
