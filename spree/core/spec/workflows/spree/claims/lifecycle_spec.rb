require 'spec_helper'

RSpec.describe 'Spree::Claims workflows' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:shipped_pair) }
  let(:line_item) { order.line_items.first }

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  def create_claim(**overrides)
    Spree::Claims::Create.call(
      order: order,
      items: [{ line_item: line_item, quantity: 1, description: 'Cracked', refund_amount: line_item.price }],
      **overrides
    )
  end

  def create_approved_claim(line_items: [line_item], send_replacement: false)
    Spree::Claim.create!(
      store: store,
      order: order,
      status: 'approved',
      approved_at: Time.current,
      claim_line_items: line_items.map do |claimed|
        Spree::ClaimLineItem.new(
          line_item: claimed,
          quantity: 1,
          send_replacement: send_replacement,
          refund_amount: send_replacement ? 0 : claimed.price
        )
      end
    )
  end

  describe Spree::Claims::Create do
    it 'opens a claim' do
      result = create_claim

      expect(result).to be_success
      expect(result.value).to be_open
    end

    it 'records the reason it was given' do
      reason = Spree::ClaimReason.create!(name: 'Claim Reason 1', store: store)

      expect(create_claim(reason: reason).value.reason).to eq(reason)
    end

    it 'refuses claiming more than was ordered' do
      result = Spree::Claims::Create.call(
        order: order,
        items: [{ line_item: line_item, quantity: line_item.quantity + 5 }]
      )

      expect(result).to be_failure
    end

    # Each claim can pay out what its units cost, so claiming the same units
    # again would pay for them twice.
    it 'refuses units an earlier claim already covers' do
      Spree::Claims::Create.call(order: order, items: [{ line_item: line_item, quantity: line_item.quantity }])

      expect(create_claim).to be_failure
    end

    it 'frees the units of a denied claim' do
      earlier = Spree::Claims::Create.call(order: order, items: [{ line_item: line_item, quantity: line_item.quantity }]).value
      earlier.update!(status: 'denied')

      expect(create_claim).to be_success
    end

    it 'lets a validate handler gate self-service claims' do
      Spree.hooks.register('claims.create.validate') { |flow| flow.reject!('claims disabled') }

      expect(create_claim).to be_failure
    end
  end

  describe Spree::Claims::Approve do
    it 'approves an open claim' do
      claim = create_claim.value

      expect(Spree::Claims::Approve.call(claim: claim).value).to be_approved
    end
  end

  describe Spree::Claims::Resolve do
    let(:claim) { create_approved_claim }

    it 'refuses an unapproved claim' do
      open_claim = create_claim.value

      expect(Spree::Claims::Resolve.call(claim: open_claim, resolution: 'refund')).to be_failure
    end

    it 'refuses an unknown resolution' do
      expect(Spree::Claims::Resolve.call(claim: claim, resolution: 'apologize')).to be_failure
    end

    # Unguarded, an unrecognised method falls through internal_refund? to the
    # gateway branch — money moving by a route the caller never asked for.
    it 'refuses an unknown refund method when refunding' do
      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'crypto')

      expect(result).to be_failure
      expect(result.error.value[:base].join).to include('original_payment')
    end

    it 'ignores the refund method when the resolution moves no money' do
      replacing = create_approved_claim(send_replacement: true)
      replacing.claim_line_items.each { |line| line.variant.stock_levels.first&.set_count_on_hand(10) }

      result = Spree::Claims::Resolve.call(claim: replacing, resolution: 'replacement', refund_method: 'crypto')

      expect(result).to be_success
      expect(replacing.order_changes.sole).to be_confirmed
    end

    # Unallocated, the replacement is indistinguishable from a fulfillment made
    # before typed movements: dispatch writes nothing and the goods leave the
    # shelf untouched.
    it 'promises the replacement stock so dispatch has something to convert' do
      replacing = create_approved_claim(send_replacement: true)
      replacing.claim_line_items.each { |line| (line.replacement_variant || line.variant).stock_levels.first&.set_count_on_hand(10) }
      # A replacement often reuses the same variant, so the new fulfillment is
      # identified by being new — not by what it carries.
      existing_ids = replacing.order.fulfillments.ids

      result = Spree::Claims::Resolve.call(claim: replacing, resolution: 'replacement')
      replacement = result.value.order.fulfillments.reload.find { |f| existing_ids.exclude?(f.id) }

      expect(replacement.stock_movements.allocated.sum(:quantity)).to be_positive
    end

    it 'refunds to store credit' do
      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')

      expect(result).to be_success
      expect(result.value).to be_resolved
      expect(result.value.resolution).to eq('refund')
      expect(Spree::StoreCredit.find_by(originator: claim)).to be_present
    end

    # Credit writes no refund row, so unless it names the order it settles the
    # order goes on reading `paid` on money the customer already has back.
    it 'leaves the order showing what the credit gave back' do
      Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')

      expect(Spree::StoreCredit.find_by(originator: claim).refunded_order).to eq(order)
      expect { order.update_statuses! }.to change { order.reload.payment_status }.
        from('paid').to('partially_refunded')
    end

    it 'refuses to refund more than the customer paid' do
      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', amount: 10_000)

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_exceeds_paid)
    end

    # Store credit writes no refund row, so without a ceiling on the order
    # every settlement could each give back the full amount paid.
    it 'refuses store credit beyond what the order can still give back' do
      create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: order.total)

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_exceeds_paid)
      expect(Spree::StoreCredit.find_by(originator: claim)).to be_nil
    end

    # A refund to the card must not follow credit that already gave the
    # order's money back.
    it 'refuses a card refund beyond what store credit left on the order' do
      create_store_credit(store: store, customer: order.customer, refunded_order: order, amount: order.total)

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_exceeds_paid)
      expect(Spree::Refund.where(originator: claim)).to be_empty
      expect(claim.reload).to have_attributes(status: 'approved', resolution: nil, resolved_at: nil)
    end

    # An order whose payment was only authorized has nothing to refund to, and
    # the refusal must leave the claim open for another way of settling it.
    it 'leaves the claim approved when the order has no captured payment to refund' do
      order.payments.update_all(status: 'pending')

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')

      expect(result).to be_failure
      expect(result.error.value).to eq(:no_refundable_payments)
      expect(claim.reload).to have_attributes(status: 'approved', resolution: nil, resolved_at: nil)
      expect(Spree::Refund.where(originator: claim)).to be_empty
    end

    it 'reopens the claim when the gateway declines the refund' do
      declined = Spree::ServiceModule::Result.new(false, claim, Spree::ServiceModule::ResultError.new(:refund_declined))
      allow(Spree.refund_create_workflow).to receive(:call).and_return(declined)

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')

      expect(result).to be_failure
      expect(claim.reload).to have_attributes(status: 'approved', resolution: nil, resolved_at: nil)
    end

    # The credit may have landed, so offering a second resolve could pay twice.
    it 'keeps the claim resolved when the gateway never answered' do
      unanswered = Spree::Refund.new(status: 'requested')
      timed_out = Spree::ServiceModule::Result.new(false, unanswered, Spree::ServiceModule::ResultError.new('timeout'))
      allow(Spree.refund_create_workflow).to receive(:call).and_return(timed_out)

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')

      expect(result).to be_failure
      expect(claim.reload).to be_resolved
    end

    # A second resolve admitted on a stale copy must not settle it again, nor
    # reopen it when its own refund is declined.
    it 'refuses a resolve that another resolve settled first' do
      stale = Spree::Claim.find(claim.id)
      Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')
      declined = Spree::ServiceModule::Result.new(false, stale, Spree::ServiceModule::ResultError.new(:refund_declined))
      allow(Spree.refund_create_workflow).to receive(:call).and_return(declined)

      result = Spree::Claims::Resolve.call(claim: stale, resolution: 'refund', refund_method: 'original_payment')

      expect(result).to be_failure
      expect(Spree.refund_create_workflow).not_to have_received(:call)
      expect(claim.reload).to have_attributes(status: 'resolved', resolution: 'refund')
    end

    # The row is refused before the gateway is asked, so nothing moved and the
    # claim can be resolved again.
    it 'reopens the claim when a concurrent refund took the balance before the gateway was asked' do
      refused = Spree::Refund.new
      refused.errors.add(:amount, :greater_than_allowed)
      allow(Spree.refund_create_workflow).to receive(:call).and_raise(ActiveRecord::RecordInvalid.new(refused))

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')

      expect(result).to be_failure
      expect(claim.reload).to have_attributes(status: 'approved', resolution: nil, resolved_at: nil)
    end

    # Another record can fail after the gateway accepted the credit (an
    # override of the refund tracking hook, say), so the money may have moved.
    it 'keeps the claim resolved when a record other than the refund row is refused' do
      allow(Spree.refund_create_workflow).to receive(:call).and_raise(ActiveRecord::RecordInvalid.new(order))

      expect do
        Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')
      end.to raise_error(ActiveRecord::RecordInvalid)
      expect(claim.reload).to be_resolved
    end

    it 'keeps the claim resolved when the gateway call raises' do
      allow(Spree.refund_create_workflow).to receive(:call).and_raise(Spree::Core::GatewayConnectionError)

      expect do
        Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')
      end.to raise_error(Spree::Core::GatewayConnectionError)
      expect(claim.reload).to be_resolved
    end

    it "leaves a settled claim's replacement choice alone when a stale resolve picks other lines" do
      claim = create_approved_claim(line_items: order.line_items, send_replacement: true)
      claim.claim_line_items.each { |line| line.variant.stock_levels.first&.set_count_on_hand(10) }
      first, second = claim.claim_line_items.order(:id).to_a
      stale = Spree::Claim.find(claim.id)
      Spree::Claims::Resolve.call(claim: claim, resolution: 'replacement', replacement_line_item_ids: [first.id])

      result = Spree::Claims::Resolve.call(claim: stale, resolution: 'replacement', replacement_line_item_ids: [second.id])

      expect(result).to be_failure
      expect(first.reload.send_replacement).to be(true)
      expect(second.reload.send_replacement).to be(false)
    end

    # Store credit writes no refund, and the seller's clawback used to hang off
    # refunds alone — so a seller could credit their own order and keep the
    # earning.
    context 'on a seller order that has already earned', events: true do
      include ActiveJob::TestHelper

      let(:seller) { create(:seller, :approved, store: store) }
      let(:order) { create(:shipped_order, store: store, seller: seller, line_items_count: 2) }

      before { Spree::SellerTransfers::Create.call(order: order) }

      it 'takes the credit back from the seller' do
        earned = seller.balance(order.currency)

        perform_enqueued_jobs { Spree::Claims::Resolve.call(claim: claim, resolution: 'refund') }

        credit = Spree::StoreCredit.find_by!(originator: claim)
        reversal = Spree::SellerTransfer.reversals_only.find_by!(store_credit: credit)
        expect(reversal.amount).to be_negative
        expect(seller.balance(order.currency)).to eq(earned + reversal.amount)
      end
    end

    it 'ships a replacement' do
      claim = create_approved_claim(send_replacement: true)
      claim.claim_line_items.each { |line| line.variant.stock_levels.first&.set_count_on_hand(10) }

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'replacement')

      expect(result).to be_success
      expect(result.value).to be_resolved
      # Flagged, and packed once — not also saved loose beside the packed copy.
      expect(order.fulfillment_items.reload.where(replacement: true).sum(:quantity)).to eq(claim.claim_line_items.sum(:quantity))
      expect(order.fulfillment_items.where(fulfillment_id: nil)).to be_empty
    end

    # The refusal comes before the claim is locked or anything is written.
    it 'refuses a replacement before settling tax while another change to the order is open' do
      claim = create_approved_claim(send_replacement: true)
      Spree::OrderChanges::Begin.call(order: order)
      expect_any_instance_of(Spree::Claim).not_to receive(:settle_tax!)

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'replacement')

      expect(result.error.value).to eq(:order_change_in_progress)
      expect(claim.reload).to be_approved
    end
  end

  describe Spree::Claims::Deny do
    it 'denies an open claim with a reason' do
      claim = create_claim.value

      result = Spree::Claims::Deny.call(claim: claim, reason: 'Outside warranty')

      expect(result.value).to be_denied
      expect(result.value.memo).to include('Outside warranty')
    end
  end

  describe Spree::Claims::Cancel do
    it 'cancels an open claim' do
      claim = create_claim.value

      expect(Spree::Claims::Cancel.call(claim: claim).value).to be_canceled
    end

    it 'refuses a resolved claim' do
      claim = create_approved_claim
      Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')

      expect(Spree::Claims::Cancel.call(claim: claim.reload)).to be_failure
    end
  end

  # V-3725: a claim's refund left out the tax charged on top of the price.
  describe 'giving back the tax the customer paid' do
    let(:order) do
      spree_orders(:shipped).tap do |order|
        order.line_items.sole.update!(price: 25)
        order.recalculate_totals!
      end
    end

    before do
      Spree::TaxLine.create!(
        provider_id: 'internal',
        order: order,
        line_item: line_item,
        amount: 2.5,
        rate: 0.1,
        label: 'Sales tax 10%'
      )
      order.payments.completed.first.update_column(:amount, 500)
    end

    def approved_claim(refund_amount:)
      claim = Spree::Claims::Create.call(
        order: order, items: [{ line_item: line_item, quantity: 1, refund_amount: refund_amount }]
      ).value
      Spree::Claims::Approve.call(claim: claim)
      claim.reload
    end

    it 'lets the refund reach the price and its tax' do
      claim = approved_claim(refund_amount: 27.5)

      expect(claim.claim_line_items.first.paid_amount).to eq(27.5)

      Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')

      expect(Spree::StoreCredit.find_by(originator: claim).amount).to eq(27.5)
      expect(claim.credited_tax_total).to eq(2.5)
    end

    it 'refuses a line refund beyond the price and its tax' do
      result = Spree::Claims::Create.call(
        order: order, items: [{ line_item: line_item, quantity: 1, refund_amount: 27.51 }]
      )

      expect(result.error.value).to eq(:refund_exceeds_paid)
    end

    it 'gives back the tax in proportion to a part refund' do
      claim = approved_claim(refund_amount: 13.75)
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_return(true)

      Spree::Claims::Resolve.call(claim: claim, resolution: 'refund', refund_method: 'original_payment')

      expect(Spree::Refund.find_by(originator: claim)).to have_attributes(amount: 13.75, tax_amount: 1.25)
    end

    # A resolve that fails after settling must not leave the claim reading as
    # one opened before claims carried tax.
    it 'still gives the tax back after an attempt that failed' do
      claim = approved_claim(refund_amount: 27.5)
      expect(Spree::Claims::Resolve.call(claim: claim, resolution: 'replacement')).to be_failure

      Spree::Claims::Resolve.call(claim: claim.reload, resolution: 'refund')

      expect(claim.credited_tax_total).to eq(2.5)
    end

    it 'leaves the tax of a settled claim alone when a stale resolve is refused' do
      claim = approved_claim(refund_amount: 27.5)
      stale = Spree::Claim.find(claim.id)
      Spree::Claims::Resolve.call(claim: claim, resolution: 'refund')

      expect(Spree::Claims::Resolve.call(claim: stale, resolution: 'replacement')).to be_failure

      expect(claim.reload.credited_tax_total).to eq(2.5)
    end

    it 'gives no tax back when only a replacement goes out' do
      claim = approved_claim(refund_amount: 0)
      line_item.variant.stock_levels.first&.set_count_on_hand(10)

      result = Spree::Claims::Resolve.call(claim: claim, resolution: 'replacement',
                                           replacement_line_item_ids: claim.claim_line_items.ids)

      expect(result).to be_success
      expect(claim.reload.credited_tax_total).to eq(0)
    end

    it 'takes the credit back when the claim is denied' do
      claim = Spree::Claims::Create.call(
        order: order, items: [{ line_item: line_item, quantity: 1, refund_amount: 27.5 }]
      ).value

      Spree::Claims::Deny.call(claim: claim)

      expect(claim.credited_tax_total).to eq(0)
    end
  end
end
