require 'spec_helper'

# Refunds go through core's workflow, and signed deliveries are parsed and then
# run through core's job, as the webhook endpoint enqueues them.
RSpec.describe SpreeStripe::Gateway, 'refunds' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: 'pk_test_1234567890', secret_key: 'sk_test_1234567890',
                     webhook_endpoint_id: 'we_test_1234567890', webhook_signing_secret: 'whsec_test_1234567890' },
      store: store
    )
  end
  let(:order) { spree_orders(:draft) }
  let(:payment) do
    create_payment(order: order, amount: order.total, status: 'completed', response_code: 'pi_refunds_123', payment_method: gateway)
  end
  let(:mark) { { SpreeStripe::Gateway::REFUND_METADATA_KEY => gateway.prefixed_id } }

  def stub_refund(status, **attributes)
    stub_request(:post, 'https://api.stripe.com/v1/refunds').
      to_return(status: 200, body: stripe_refund(status, **attributes).to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def stripe_refund(status, **attributes)
    { id: 're_refunds_123', object: 'refund', status: status, metadata: mark }.merge(attributes)
  end

  def refund_payment
    Spree::Refunds::Create.call(payment: payment, amount: 1)
  end

  def parse(type, refund)
    body = { id: 'evt_1', object: 'event', type: type, data: { object: refund } }.to_json
    timestamp = Time.current
    signature = Stripe::Webhook::Signature.compute_signature(timestamp, body, gateway.preferred_webhook_signing_secret)
    header = Stripe::Webhook::Signature.generate_header(timestamp, signature)

    gateway.parse_webhook_event(body, { 'HTTP_STRIPE_SIGNATURE' => header })
  end

  def deliver(type, refund)
    outcome = parse(type, refund)
    Spree::Payments::HandleModificationWebhookJob.perform_now(
      payment_method_id: gateway.id, action: outcome[:action].to_s, reference: outcome[:reference],
      metadata: outcome[:metadata], received_at: Time.current.iso8601
    )
  end

  describe 'the answer to a refund' do
    it 'completes a refund Stripe has made, marked as this gateway\'s' do
      request = stub_refund('succeeded')

      expect(refund_payment.value).to have_attributes(status: 'completed', transaction_id: 're_refunds_123')
      sent = mark.merge(SpreeStripe::Gateway::REFUND_ID_METADATA_KEY => payment.refunds.sole.prefixed_id)
      expect(request.with(body: hash_including('metadata' => sent))).to have_been_requested.once
    end

    %w[pending requires_action].each do |status|
      it "keeps a refund Stripe answers as #{status} requested" do
        stub_refund(status)

        expect(refund_payment.value).to have_attributes(status: 'requested', transaction_id: 're_refunds_123')
      end
    end

    %w[failed canceled].each do |status|
      it "fails a refund Stripe answers as #{status}" do
        stub_refund(status)

        expect(refund_payment).to be_failure
        expect(payment.refunds.sole).to have_attributes(
          status: 'failed', failure_reason: "Stripe did not complete the refund (#{status})."
        )
      end
    end

    it 'keeps the reason Stripe gives' do
      stub_refund('failed', failure_reason: 'expired_or_canceled_card')
      refund_payment

      expect(payment.refunds.sole.failure_reason).to eq('Stripe did not complete the refund (expired_or_canceled_card).')
    end
  end

  describe 'the outcome Stripe reports later' do
    let(:refund) { payment.refunds.sole }

    before do
      stub_refund('pending')
      refund_payment
    end

    it 'completes the refund once Stripe has made it' do
      deliver('refund.updated', stripe_refund('succeeded'))

      expect(refund).to be_completed
    end

    it 'completes the refund on the event an older Stripe API version sends' do
      deliver('charge.refund.updated', stripe_refund('succeeded'))

      expect(refund).to be_completed
    end

    it 'fails the refund with the reason Stripe gives' do
      deliver('refund.failed', stripe_refund('failed', failure_reason: 'insufficient_funds'))

      expect(refund).to have_attributes(status: 'failed', failure_reason: 'insufficient_funds')
    end

    it 'fails a refund Stripe canceled' do
      deliver('refund.updated', stripe_refund('canceled'))

      expect(refund).to be_failed
    end

    it 'fails a refund that had already completed' do
      deliver('refund.updated', stripe_refund('succeeded'))
      deliver('refund.failed', stripe_refund('failed', failure_reason: 'expired_or_canceled_card'))

      expect(refund).to be_failed
    end

    it 'does not act while the refund is still pending' do
      expect(parse('refund.updated', stripe_refund('pending'))).to be_nil
    end
  end

  describe 'which refunds are reported' do
    it 'reports a marked refund before it is saved' do
      expect(parse('refund.updated', stripe_refund('succeeded'))).
        to eq(action: :refund_succeeded, reference: 're_refunds_123', metadata: {})
    end

    it 'reports an unmarked refund Spree holds, made before refunds were marked' do
      create_refund(payment: payment, amount: 1, transaction_id: 're_refunds_123')

      expect(parse('refund.failed', stripe_refund('failed', metadata: {}))).to include(action: :refund_failed)
    end

    it 'ignores the failure of a refund Stripe refused at once' do
      stub_refund('failed')
      refund_payment
      own = mark.merge(SpreeStripe::Gateway::REFUND_ID_METADATA_KEY => payment.refunds.sole.prefixed_id)

      expect(parse('refund.failed', stripe_refund('failed', metadata: own))).to be_nil
    end

    it 'reports the failure of a pending refund again on a repeat delivery' do
      stub_refund('pending')
      refund_payment
      own = mark.merge(SpreeStripe::Gateway::REFUND_ID_METADATA_KEY => payment.refunds.sole.prefixed_id)
      deliver('refund.failed', stripe_refund('failed', metadata: own))

      expect(parse('charge.refund.updated', stripe_refund('failed', metadata: own))).to include(action: :refund_failed)
    end

    it 'ignores a refund made in the Stripe dashboard' do
      expect(parse('refund.updated', stripe_refund('succeeded', metadata: {}))).to be_nil
    end

    it 'ignores a refund another gateway made on the same Stripe account' do
      other = { SpreeStripe::Gateway::REFUND_METADATA_KEY => 'pm_other' }

      expect(parse('refund.updated', stripe_refund('succeeded', metadata: other))).to be_nil
    end
  end
end
