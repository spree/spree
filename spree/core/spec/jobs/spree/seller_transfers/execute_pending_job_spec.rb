require 'spec_helper'

RSpec.describe Spree::SellerTransfers::ExecutePendingJob do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) do
    Spree::Seller.create!(
      name: 'Seller 1',
      status: 'approved',
      terms_accepted_at: Time.current,
      store: store,
      payouts_enabled_at: Time.current
    )
  end

  def pending_earning(amount = 40)
    create_seller_transfer(
      seller: seller,
      store: store,
      order: Spree::Order.create!(email: 'buyer@example.com', store: store, seller: seller),
      amount: amount,
      status: 'pending'
    )
  end

  it 'sends what the provider could not be asked about before' do
    transfer = pending_earning

    described_class.perform_now(seller.id)

    expect(transfer.reload).to be_completed
  end

  context "when an earning's workflow stopped before taking back what was refunded earlier" do
    let!(:transfer) { pending_earning.tap { |earning| earning.update!(earlier_refunds_pending: true) } }

    it 'has the workflow finish that, then sends the earning' do
      expect(Spree::SellerTransfers::Create).to receive(:call).with(order: transfer.order).and_call_original

      described_class.perform_now(seller.id)

      expect(transfer.reload).to have_attributes(earlier_refunds_pending: false, status: 'completed')
    end

    it 'leaves the earning unsent while that still fails' do
      allow(Spree::SellerTransfers::Create).to receive(:call).and_raise(ActiveRecord::ConnectionTimeoutError)

      described_class.perform_now(seller.id)

      expect(transfer.reload).to have_attributes(earlier_refunds_pending: true, status: 'pending')
    end
  end

  # A reversal is asked of the provider its earning names, so an earning
  # sent by a provider it does not name would be taken back from the wrong one.
  context 'when an earning was written under another provider' do
    before { stub_const('OtherPayoutProvider', Class.new(Spree::PayoutProvider::System)) }

    let!(:transfer) { pending_earning.tap { |earning| earning.update!(provider: 'OtherPayoutProvider') } }

    def reversal_under_other(**attributes)
      create_seller_transfer(kind: 'refund_reversal', amount: -5, seller: seller, store: store, order: transfer.order,
                             reversed_from: transfer, provider: 'OtherPayoutProvider', **attributes)
    end

    it 'names the provider that sends it, on its waiting reversals too' do
      reversal = reversal_under_other(status: 'pending')

      described_class.perform_now(seller.id)

      expect(transfer.reload).to have_attributes(provider: 'Spree::PayoutProvider::System', status: 'completed')
      expect(reversal.reload).to have_attributes(provider: 'Spree::PayoutProvider::System', status: 'completed')
    end

    # Nothing had been sent, so the other provider took nothing back.
    it 'has the sender take back a reversal the other provider marked done' do
      reversal = reversal_under_other(status: 'completed')
      taken_back = []
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!).and_wrap_original do |original, row|
        taken_back << row.id
        original.call(row)
      end

      described_class.perform_now(seller.id)

      expect(taken_back).to eq([reversal.id])
      expect(reversal.reload).to have_attributes(provider: 'Spree::PayoutProvider::System', status: 'completed')
    end

    it 'leaves a reversal a settlement has claimed' do
      payout = Spree::SellerPayout.create!(currency: 'USD', amount: 20, provider: 'OtherPayoutProvider', seller: seller)
      reversal = reversal_under_other(status: 'completed', payout: payout)

      described_class.perform_now(seller.id)

      expect(reversal.reload).to have_attributes(provider: 'OtherPayoutProvider', status: 'completed')
    end
  end

  # A run can take minutes, and each row is read again as its turn comes.
  context 'when another run parks a row after this one listed it' do
    let(:parked) { [] }

    # What a run does to a row whose provider could not say what happened.
    def park_the_other(rows, current)
      return if parked.any?

      parked << rows.find { |row| row.id != current.id }.tap { |row| row.update!(status: 'unresolved') }
    end

    it 'does not send that earning' do
      earnings = [pending_earning(40), pending_earning(30)]
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:transfer!).and_wrap_original do |original, row|
        park_the_other(earnings, row)
        original.call(row)
      end

      described_class.perform_now(seller.id)

      expect(parked.first.reload).to be_unresolved
    end

    it 'does not take that reversal back' do
      earning = create_seller_transfer(status: 'completed', seller: seller, amount: 40,
                                       order: spree_orders(:empty).tap { |order| order.update!(seller: seller) })
      reversals = Array.new(2) do
        create_seller_transfer(kind: 'refund_reversal', amount: -5, seller: seller, order: earning.order,
                               reversed_from: earning, status: 'processing')
      end
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!).and_wrap_original do |original, row|
        park_the_other(reversals, row)
        original.call(row)
      end

      described_class.perform_now(seller.id)

      expect(parked.first.reload).to be_unresolved
    end
  end

  # Solid Queue adds limits_concurrency when it loads, which the test
  # application does not, so the declaration is read by loading the job again.
  it 'runs one at a time for a seller' do
    declared = nil
    described_class.define_singleton_method(:limits_concurrency) { |**options| declared = options }

    silence_warnings { load Spree::Core::Engine.root.join('app/jobs/spree/seller_transfers/execute_pending_job.rb').to_s }

    expect(declared).to include(to: 1)
    expect(declared[:key].call(seller.id)).to eq(seller.id)
  ensure
    described_class.singleton_class.send(:remove_method, :limits_concurrency)
  end

  it 'counts toward the balance once sent, so the next sweep settles it' do
    pending_earning

    expect { described_class.perform_now(seller.id) }.to change { seller.balance('USD') }.from(0).to(40)
  end

  it 'leaves an earning a settlement has already claimed' do
    transfer = pending_earning
    transfer.update!(payout: Spree::SellerPayout.create!(
      currency: 'USD',
      amount: 20,
      provider: 'Spree::PayoutProvider::System',
      seller: seller
    ))

    described_class.perform_now(seller.id)

    expect(transfer.reload).to be_pending
  end

  it "sends the earnings in the seller's own store" do
    other_store = spree_stores(:other)
    seller = Spree::Seller.create!(
      name: 'Seller 2',
      status: 'approved',
      terms_accepted_at: Time.current,
      store: other_store,
      payouts_enabled_at: Time.current
    )
    create_seller_transfer(
      seller: seller,
      amount: 40,
      status: 'pending',
      order: Spree::Order.create!(email: 'buyer@example.com', store: other_store, seller: seller)
    )
    sent_in = []
    allow_any_instance_of(Spree::PayoutProvider::System).to receive(:transfer!) { sent_in << Spree::Current.store }

    described_class.perform_now(seller.id)

    expect(sent_in).to eq([other_store])
  end

  # One seller's stuck earning must not stop the rest.
  it 'carries on past an earning the provider refuses' do
    first = pending_earning(40)
    second = pending_earning(30)
    allow_any_instance_of(Spree::PayoutProvider::System).to receive(:transfer!).and_wrap_original do |original, transfer|
      raise StandardError, 'provider down' if transfer.id == first.id

      original.call(transfer)
    end

    described_class.perform_now(seller.id)

    expect(first.reload).to be_pending
    expect(second.reload).to be_completed
  end

  # A reversal parks in `processing` the same way an earning does, and its
  # amount is negative — sending one would pay the seller the money it exists
  # to take back.
  it 'never sends a reversal as a payment' do
    earning = create_seller_transfer(
      status: 'completed',
      seller: seller,
      amount: 40,
      order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
    )
    reversal = create_seller_transfer(
      seller: seller,
      amount: -15,
      kind: 'refund_reversal',
      status: 'processing',
      reversed_from: earning,
      order: spree_orders(:other_empty).tap { |order| order.update!(seller: seller) }
    )

    expect_any_instance_of(Spree::PayoutProvider::System).not_to receive(:transfer!).with(reversal)

    described_class.perform_now(seller.id)

    expect(reversal.reload).to be_completed
  end

  # A reversal can only be taken from an earning that was sent, so the earning
  # goes first and the reversal finds it done.
  it 'reverses a refused reversal after sending its earning' do
    earning = pending_earning
    reversal = create_seller_transfer(
      kind: 'refund_reversal',
      amount: -5,
      seller: seller,
      order: earning.order,
      reversed_from: earning,
      status: 'processing'
    )
    allow_any_instance_of(Spree::PayoutProvider::System).to receive(:reverse!).and_wrap_original do |original, row|
      raise Spree::Core::GatewayError, 'earning not sent' unless row.reversed_from.reload.completed?

      original.call(row)
    end

    described_class.perform_now(seller.id)

    expect(reversal.reload).to be_completed
  end

  # A seller suspended after a wave of refunds is the one whose money most
  # needs to come back.
  it 'reverses for a seller who can no longer be paid' do
    earning = create_seller_transfer(
      status: 'completed',
      seller: seller,
      amount: 40,
      order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
    )
    reversal = create_seller_transfer(
      kind: 'refund_reversal',
      amount: -5,
      seller: seller,
      order: earning.order,
      reversed_from: earning,
      status: 'processing'
    )
    allow(Spree::PayoutProvider::System).to receive(:requires_payout_account?).and_return(true)
    seller.update!(payouts_enabled_at: nil)

    described_class.perform_now(seller.id)

    expect(reversal.reload).to be_completed
  end

  it 'does nothing for a seller the provider still will not accept' do
    allow(Spree::PayoutProvider::System).to receive(:requires_payout_account?).and_return(true)
    seller.update!(payouts_enabled_at: nil)
    transfer = pending_earning

    described_class.perform_now(seller.id)

    expect(transfer.reload).to be_pending
  end

  # This job is the retry, so leaving an earning it could not account for in a
  # retryable state means the next run sends the same money again.
  context 'when the provider cannot say whether the money moved' do
    before do
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:transfer!).
        and_raise(Spree::Core::AmbiguousGatewayError, 'connection timed out')
    end

    it 'parks the earning where no later run will send it' do
      transfer = pending_earning

      described_class.perform_now(seller.id)

      expect(transfer.reload).to be_unresolved
    end

    it 'does not offer it again on the next run' do
      pending_earning
      described_class.perform_now(seller.id)

      expect(seller.seller_transfers.earnings.retryable).to be_empty
    end

    it 'keeps an outcome recorded while the call was out' do
      transfer = pending_earning
      allow_any_instance_of(Spree::PayoutProvider::System).to receive(:transfer!) do |_provider, row|
        Spree::SellerTransfer.where(id: row.id).update_all(status: 'completed')
        raise Spree::Core::AmbiguousGatewayError, 'connection timed out'
      end

      described_class.perform_now(seller.id)

      expect(transfer.reload).to be_completed
    end
  end

  # A refusal means the money did not move, so the earning is still owed.
  it 'leaves a refused earning for the next run' do
    allow_any_instance_of(Spree::PayoutProvider::System).to receive(:transfer!).
      and_raise(StandardError, 'gateway down')
    transfer = pending_earning

    described_class.perform_now(seller.id)

    expect(transfer.reload).to be_pending
  end
end
