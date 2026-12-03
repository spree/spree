require 'spec_helper'

RSpec.describe SpreeAdyen::CaptureAuthorisedHeldPayments do
  subject(:call) { described_class.new.call(workflow) }

  let(:store) { @default_store }
  let(:gateway) { create(:adyen_gateway, :configured, store: store) }
  let(:order) { create(:completed_order_with_totals, store: store) }
  let(:payment_session) { create(:adyen_payment_session, owner: order, payment_method: gateway, amount: order.total) }
  let(:capture_due) { { Spree::PaymentSessions::Adyen::CAPTURE_DUE => true } }
  let!(:payment) do
    create(:payment, order: order, payment_method: gateway, response_code: payment_session.external_id, amount: order.total,
                     status: 'pending', source: nil, skip_source_requirement: true,
                     metadata: { 'adyen_psp_reference' => 'PSP0000000000001', 'adyen_variant' => 'klarna' }.merge(capture_due))
  end
  # The workflow defines its argument readers when it runs, so a verifying double cannot stand in.
  let(:workflow) { double('Spree::Payments::HandleWebhook', payment_session: payment_session) }
  let(:subscriber) { instance_double(SpreeAdyen::CaptureHeldPaymentsSubscriber, capture: nil) }

  before { allow(SpreeAdyen::CaptureHeldPaymentsSubscriber).to receive(:new).and_return(subscriber) }

  it 'is registered after every webhook settles a session' do
    expect(Spree.hooks.for('payments.handle_webhook.after_handle')).to include(an_instance_of(described_class))
  end

  it "captures the placed order's held payments once, clearing the due capture" do
    call

    expect(subscriber).to have_received(:capture).with(order)
    expect(payment.reload.metadata).not_to have_key(Spree::PaymentSessions::Adyen::CAPTURE_DUE)
    expect(payment.metadata['adyen_psp_reference']).to eq('PSP0000000000001')
  end

  it 'still captures on a retried job, since the due capture outlives the delivery that marked it' do
    described_class.new.call(double('Spree::Payments::HandleWebhook', payment_session: Spree::PaymentSession.find(payment_session.id)))

    expect(subscriber).to have_received(:capture).with(order)
  end

  context 'without a due capture' do
    let(:capture_due) { {} }

    it 'leaves the payment to the order.placed capture' do
      call

      expect(subscriber).not_to have_received(:capture)
    end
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
