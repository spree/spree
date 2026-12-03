require 'spec_helper'

RSpec.describe SpreeAdyen::CaptureAuthorisedHeldPayments do
  subject(:call) { described_class.new.call(workflow) }

  let(:store) { @default_store }
  let(:gateway) { create(:adyen_gateway, :configured, store: store) }
  let(:order) { create(:completed_order_with_totals, store: store) }
  let(:payment_session) { create(:adyen_payment_session, owner: order, payment_method: gateway, amount: order.total) }
  # The workflow defines its argument readers when it runs, so a verifying double cannot stand in.
  let(:workflow) { double('Spree::Payments::HandleWebhook', payment_session: payment_session) }
  let(:subscriber) { instance_double(SpreeAdyen::CaptureHeldPaymentsSubscriber, capture: nil) }

  before do
    allow(SpreeAdyen::CaptureHeldPaymentsSubscriber).to receive(:new).and_return(subscriber)
    allow(payment_session).to receive(:authorised_after_receipt?).and_return(true)
  end

  it 'is registered after every webhook settles a session' do
    expect(Spree.hooks.for('payments.handle_webhook.after_handle')).to include(an_instance_of(described_class))
  end

  it "captures the placed order's held payments" do
    call

    expect(subscriber).to have_received(:capture).with(order)
  end

  it 'leaves a webhook that authorised nothing late to the order.placed capture' do
    allow(payment_session).to receive(:authorised_after_receipt?).and_return(false)

    call

    expect(subscriber).not_to have_received(:capture)
  end

  it 'leaves an order not placed yet to its order.placed event' do
    order.update_columns(completed_at: nil)

    call

    expect(subscriber).not_to have_received(:capture)
  end

  it "leaves another gateway's session alone" do
    allow(workflow).to receive(:payment_session).and_return(create(:bogus_payment_session, order: order))

    call

    expect(subscriber).not_to have_received(:capture)
  end
end
