require 'spec_helper'

# Dispatching a parcel in a split checkout draws on a payment several orders
# share, so what it may take is bounded by this order's own recorded share.
RSpec.describe Spree::Fulfillment, 'capture on dispatch in a split checkout' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:group) do
    Spree::OrderGroup.create!(
      customer: spree_customers(:jane),
      currency: 'USD',
      email: 'buyer@example.com',
      store: store
    )
  end

  def create_order(**attributes)
    Spree::Order.create!(store: store, order_group: group, customer: group.customer, email: 'buyer@example.com', currency: 'USD', **attributes)
  end

  let!(:seller_order) { create_order(seller: seller, total: 40) }
  let!(:first_party_order) { create_order(total: 60) }

  let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store, capture_method: 'on_dispatch') }
  let(:payment) do
    Spree::Payment.create!(
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      order: nil,
      cart: nil,
      order_group: group,
      amount: 100,
      status: 'pending',
      payment_method: payment_method
    )
  end

  let!(:seller_split) do
    Spree::PaymentSplit.create!(
      currency: 'USD',
      captured_amount: 0,
      refunded_amount: 0,
      payment: payment,
      order: seller_order,
      authorized_amount: 40
    )
  end
  let!(:first_party_split) do
    Spree::PaymentSplit.create!(
      currency: 'USD',
      captured_amount: 0,
      refunded_amount: 0,
      payment: payment,
      order: first_party_order,
      authorized_amount: 60
    )
  end

  # A parcel worth more than this order's share of the shared payment.
  def dispatch(order, worth:)
    fulfillment = Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse))
    allow(fulfillment).to receive(:final_price_with_items).and_return(BigDecimal(worth))
    fulfillment.send(:process_order_payments)
    fulfillment
  end

  before { payment }

  it 'passes by a shared payment waiting on its provider' do
    payment.update!(status: 'requested')
    expect(Spree.payment_capture_workflow).not_to receive(:call)

    dispatch(seller_order, worth: 40)

    expect(captured_for(seller_order)).to eq(0)
  end

  context 'when the provider answers the capture later' do
    let(:payment_method) do
      Spree::Gateway::Bogus.create!(
        name: 'Credit Card 1',
        store: store,
        capture_method: 'on_dispatch',
        preferred_requested_mode: true
      )
    end

    it 'keeps the share authorized, its claim held until the provider answers' do
      dispatch(seller_order, worth: 40)

      expect(payment.reload).to be_requested
      expect(seller_split.reload).to have_attributes(captured_amount: 0, claimed_amount: 40)
    end

    def answer(action)
      Spree::Payments::HandleModificationWebhook.call(
        payment_method: payment_method, action: action, record: payment.reload.capture_events.sole
      )
    end

    it 'records the share as captured once the provider confirms' do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:authorize).
        and_return(Spree::PaymentResponse.new(true, 'ok', {}, authorization: 'BGS-REMAINDER'))
      dispatch(seller_order, worth: 40)

      answer(:capture_succeeded)

      expect(seller_split.reload).to have_attributes(captured_amount: 40, claimed_amount: 0)
      expect(captured_for(first_party_order)).to eq(0)
    end

    it "settles no more than the capture's amount across shares in flight" do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:authorize).
        and_return(Spree::PaymentResponse.new(true, 'ok', {}, authorization: 'BGS-REMAINDER'))
      dispatch(seller_order, worth: 40)
      first_party_split.update_columns(claimed_amount: 20)

      answer(:capture_succeeded)

      expect(seller_split.reload).to have_attributes(captured_amount: 40, claimed_amount: 0)
      expect(first_party_split.reload.claimed_amount).to eq(20)
    end

    it 'releases the claim when the provider refuses' do
      dispatch(seller_order, worth: 40)

      answer(:capture_failed)

      expect(seller_split.reload).to have_attributes(captured_amount: 0, claimed_amount: 0)
    end

    it "takes the share's captured money back on a failure after success" do
      allow_any_instance_of(Spree::Gateway::Bogus).to receive(:authorize).
        and_return(Spree::PaymentResponse.new(true, 'ok', {}, authorization: 'BGS-REMAINDER'))
      dispatch(seller_order, worth: 40)
      answer(:capture_succeeded)

      answer(:capture_failed)

      expect(seller_split.reload.captured_amount).to eq(0)
      expect(seller_order.reload.payment_total).to eq(0)
    end
  end

  it 'captures no more than the order’s own share' do
    dispatch(seller_order, worth: 100)

    expect(captured_for(seller_order)).to eq(40)
  end

  # A partial capture forks the payment, and the uncaptured shares move to the
  # remainder with the money — so an order's position is the sum of its shares
  # across every payment the group holds, not one row.
  def captured_for(order)
    order.payment_splits.sum(:captured_amount)
  end

  def authorized_for(order)
    order.payment_splits.sum(:authorized_amount)
  end

  it 'leaves the sibling’s money untouched and still capturable' do
    dispatch(seller_order, worth: 100)

    expect(captured_for(first_party_order)).to eq(0)
    expect(authorized_for(first_party_order)).to eq(60)
  end

  it 'lets each order capture its own share in turn' do
    dispatch(seller_order, worth: 40)
    dispatch(first_party_order, worth: 60)

    expect(captured_for(seller_order)).to eq(40)
    expect(captured_for(first_party_order)).to eq(60)
  end

  it 'takes nothing more once the share is used up' do
    dispatch(seller_order, worth: 40)

    expect { dispatch(seller_order, worth: 40) }.not_to change { captured_for(seller_order) }
  end

  it 'reports the order as paid once its share is captured' do
    dispatch(seller_order, worth: 40)
    Spree::Orders::UpdateStatuses.call(order: seller_order)

    expect(seller_order.reload.payment_status).to eq('paid')
  end

  # Without this a dispatched order reads as paid while still showing its whole
  # total outstanding, which is the badge above disagreeing with the money.
  it "carries what it drew onto the order's payment total, and no sibling's" do
    expect { dispatch(seller_order, worth: 40) }.
      to change { seller_order.reload.payment_total }.from(0).to(40)

    expect(first_party_order.reload.payment_total).to be_zero
  end

  # Reserving money is not taking it, and locking the order from inside the
  # share's lock would deadlock two sellers dispatching at once.
  it 'leaves the payment total alone while a claim is merely reserved' do
    expect { seller_split.update!(claimed_amount: 10) }.
      not_to change { seller_order.reload.payment_total }
  end
end
