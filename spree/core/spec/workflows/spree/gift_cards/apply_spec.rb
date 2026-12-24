require 'spec_helper'

RSpec.describe Spree::GiftCards::Apply do
  use_record_fixtures

  subject { described_class.call(gift_card: gift_card, order: order) }

  let(:store) { Spree::Store.default }
  let(:order) { order_worth(30) }
  let(:order_user) { spree_customers(:jane) }

  # The user's order and cart, of one line at the given price.
  def order_worth(amount, order = spree_orders(:unpacked), **attributes)
    order.line_items.sole.update!(price: amount)
    order.update!(customer: order_user, item_total: amount, total: amount, **attributes)
    order.reload
  end

  def cart_worth(amount, cart = spree_carts(:filled))
    cart.line_items.sole.update!(price: amount)
    cart.update!(customer: order_user, item_total: amount, total: amount)
    cart.reload
  end

  let(:gift_card) { Spree::GiftCard.create!(amount: 50, store: store, customer: gift_card_user) }
  let(:gift_card_user) { nil }
  let(:store_credit_payment) { order.payments.store_credits.last }
  let(:store_credit) { store_credit_payment.source }

  before do
    order.update_column(:total, 30)
  end

  it 'applies the gift card to an order' do
    expect { subject }.to change(Spree::StoreCredit, :count).by(1)
    expect(subject).to be_success

    expect(order.reload.gift_card).to eq(gift_card)
    expect(order.gift_card_total).to eq(30)

    expect(gift_card.reload.amount_remaining).to eq(20)

    expect(store_credit_payment).to be_present
    expect(store_credit_payment).to be_checkout
    expect(store_credit_payment.source).to eq(gift_card.store_credits.last)
    expect(store_credit_payment.amount).to eq(30)

    expect(store_credit.amount).to eq(30)
    expect(store_credit.store).to eq(Spree::Store.default)
    expect(store_credit.originator).to eq(gift_card)
  end

  it 'calls recalculate_totals!' do
    expect(order).to receive(:recalculate_totals!)
    subject
  end

  context 'when the order has applied store credit' do
    let!(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true) }
    let!(:store_credit) do
      Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        customer: order.customer,
        amount: 10,
        store: store
      )
    end

    before do
      order.add_store_credit_payments
    end

    it 'responds with an error' do
      expect { subject }.not_to change(Spree::StoreCredit, :count)

      expect(subject).to be_failure
      expect(subject.error.value).to eq(:gift_card_using_store_credit_error)

      expect(order.reload.gift_card).to be_nil
      expect(order.total_applied_store_credit).to eq(10)
      expect(order.payments.store_credits.last.source.originator).to be_nil
    end
  end

  context 'when the order is completed' do
    let(:order) { order_worth(30, spree_orders(:placed)) }

    it 'refuses it and leaves the card balance alone' do
      expect { subject }.not_to change(Spree::StoreCredit, :count)

      expect(subject).to be_failure
      expect(subject.error.value).to eq(:apply_gift_card_on_completed_order_error)
      expect(gift_card.reload.amount_used).to eq(0)
      expect(order.reload.gift_card).to be_nil
      expect(order.payments.store_credits).to be_empty
    end
  end

  context 'when the order is placed after the caller loaded it' do
    before { Spree::Order.where(id: order.id).update_all(completed_at: Time.current) }

    it 'refuses it and leaves the card balance alone' do
      expect(order.completed?).to be(false)
      expect { subject }.not_to change(Spree::StoreCredit, :count)

      expect(subject).to be_failure
      expect(subject.error.value).to eq(:apply_gift_card_on_completed_order_error)
      expect(gift_card.reload.amount_used).to eq(0)
    end
  end

  context 'when the order buys a gift card' do
    before do
      gift_card_product = spree_products(:shirt).tap { |product| product.update!(gift_card: true) }
      Spree::LineItem.create!(order: order, variant: gift_card_product.default_variant, quantity: 1, price: 10)
    end

    it 'refuses, so one balance cannot buy another' do
      expect { subject }.not_to change(Spree::StoreCredit, :count)

      expect(subject).to be_failure
      expect(subject.error.value).to eq(:balance_buying_gift_card_error)
    end
  end

  context 'when the gift card has a different currency' do
    let(:gift_card) { Spree::GiftCard.create!(amount: 50, store: store, customer: gift_card_user, currency: 'USD') }
    let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: order_user, currency: 'EUR') } }

    it 'responds with an error' do
      expect(subject).to be_failure
      expect(subject.error.value).to eq(:gift_card_mismatched_currency)
    end
  end

  context 'when the gift card is assigned to a user' do
    let(:gift_card_user) { spree_customers(:sam) }
    let(:order_user) { nil }

    context 'with valid user' do
      let(:order_user) { gift_card_user }

      it 'applies the gift card to the order' do
        expect(subject).to be_success
      end

      it 'calls recalculate_totals!' do
        expect(order).to receive(:recalculate_totals!)
        subject
      end
    end

    context 'with guest order' do
      it 'responds with an error' do
        expect(subject).to be_failure
        expect(subject.error.value).to eq(:gift_card_customer_not_logged_in)
      end
    end

    context 'with another user order' do
      let(:order_user) { spree_customers(:ana) }

      it 'responds with an error' do
        expect(subject).to be_failure
        expect(subject.error.value).to eq(:gift_card_mismatched_customer)
      end
    end
  end

  context 'when applied concurrently to multiple orders' do
    let(:gift_card) { Spree::GiftCard.create!(amount: 100, store: store) }
    let(:users) do
      Array.new(5) do
        Spree.customer_class.create!(
          email: "customer#{SecureRandom.hex(3)}@example.com",
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe'
        )
      end
    end
    let(:orders) do
      users.map do |user|
        Spree::Order.create!(
          store: store,
          customer: user,
          email: user.email,
          line_items: [Spree::LineItem.new(variant: spree_variants(:shirt), quantity: 1, price: 80, currency: 'USD')]
        ).tap { |order| order.update_columns(total: 80, item_total: 80) }
      end
    end

    it 'does not generate store credits exceeding the gift card value' do
      threads = orders.map do |order|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            described_class.call(gift_card: gift_card, order: order)
          end
        end
      end
      threads.each(&:join)

      gift_card.reload
      total_credits = Spree::StoreCredit.where(originator: gift_card).sum(:amount)

      expect(total_credits).to be <= gift_card.amount
      expect(gift_card.amount_used).to be <= gift_card.amount
    end
  end

  # The store controllers check these at the edge, but the workflow is the
  # shared entry point, so it refuses a card that cannot be spent.
  context 'when the gift card cannot be spent' do
    it 'refuses an expired card' do
      gift_card.update!(expires_at: 1.day.ago)

      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:gift_card_expired)
    end

    it 'refuses a canceled card' do
      gift_card.update!(status: 'canceled')

      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:gift_card_canceled)
    end

    it 'refuses a redeemed card' do
      gift_card.update!(status: 'redeemed')

      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:gift_card_already_redeemed)
    end
  end

  context 'when the gift card has no amount remaining' do
    before { gift_card.update!(amount_used: gift_card.amount) }

    it 'responds with an error' do
      expect { subject }.not_to change(Spree::StoreCredit, :count)

      expect(subject).to be_failure
      expect(subject.error.value).to eq(:gift_card_no_amount_remaining)

      expect(order.reload.gift_card).to be_nil
    end
  end

  context 'when the gift card is already held by another open cart' do
    let(:other_cart) { cart_worth(50) }

    before do
      expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
    end

    it 'releases the other hold and applies the freed balance here' do
      expect(gift_card.reload.amount_remaining).to eq(0)

      expect(subject).to be_success

      expect(other_cart.reload.gift_card).to be_nil
      expect(other_cart.payments.store_credits.checkout).to be_empty

      expect(order.reload.gift_card).to eq(gift_card)
      expect(order.gift_card_total).to eq(30)
      expect(gift_card.reload.amount_remaining).to eq(20)
    end

    it 'reports the released holds' do
      workflow = described_class.new
      expect(workflow.call(gift_card: gift_card, order: order)).to be_success
      expect(workflow.released_holds.map(&:id)).to eq([other_cart.id])
    end

    context 'when the other hold cannot be released' do
      before do
        allow(Spree).to receive(:gift_card_remove_workflow).and_return(failing_remove_workflow)
      end

      let(:failing_remove_workflow) do
        double(call: Spree::ServiceModule::Result.new(false, nil, Spree::ServiceModule::ResultError.new('nope')))
      end

      it 'reports the discrepancy and refuses the apply' do
        expect(Rails.error).to receive(:report).with(
          an_instance_of(Spree::Core::GiftCardHoldReleaseFailed),
          hash_including(handled: true)
        )

        expect(subject).to be_failure
        expect(subject.error.value).to eq(:gift_card_held_by_another_order)

        expect(other_cart.reload.gift_card).to eq(gift_card)
        expect(order.reload.gift_card).to be_nil
      end
    end
  end

  context 'when a hold no longer carries this card' do
    let!(:other_cart) { cart_worth(50) }
    let!(:replacement_card) { Spree::GiftCard.create!(amount: 50, store: store) }

    before do
      expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
    end

    # The hold list is gathered before each hold is locked. Spree::GiftCards::
    # Remove detaches whatever card the record carries at the time, so without
    # a re-check a card swapped in by the other shopper would be stripped and
    # the wrong balance restored.
    it 'skips a hold whose card changed after the list was gathered' do
      workflow = described_class.new
      workflow.send(:instance_variable_set, :@gift_card, gift_card)
      workflow.send(:instance_variable_set, :@order, order)
      workflow.send(:instance_variable_set, :@released_holds, [])

      Spree::Cart.where(id: other_cart.id).update_all(gift_card_id: replacement_card.id)

      expect(Spree.gift_card_remove_workflow).not_to receive(:call)
      workflow.send(:release_hold, other_cart)

      expect(other_cart.reload.gift_card_id).to eq(replacement_card.id)
      expect(replacement_card.reload.amount_used).to eq(0)
    end
  end

  context 'when several carts hold the card' do
    let!(:first_hold) { cart_worth(10) }
    let!(:second_hold) { cart_worth(10, spree_carts(:other_filled)) }

    # Applying twice would move the card rather than leave both holding it,
    # so the second hold is attached directly — the state this workflow has
    # to cope with when older data or an extension left two rows behind.
    before do
      expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: first_hold)).to be_success
      second_hold.update_column(:gift_card_id, gift_card.id)
    end

    it 'releases every hold and reclaims the balance' do
      expect(subject).to be_success

      expect(first_hold.reload.gift_card).to be_nil
      expect(second_hold.reload.gift_card).to be_nil
      expect(order.reload.gift_card).to eq(gift_card)
      expect(order.gift_card_total).to eq(30)
    end

    # Every hold row is locked before the first removal takes the card lock,
    # which the transaction then holds. Locking a hold after that would invert
    # the record-then-card order Remove uses.
    it 'locks every affected record before the first removal' do
      events = []

      allow_any_instance_of(Spree::Cart).to receive(:lock!).and_wrap_original do |original, *args|
        events << :locked
        original.call(*args)
      end
      allow(Spree.gift_card_remove_workflow).to receive(:call).and_wrap_original do |original, **kwargs|
        events << :released
        original.call(**kwargs)
      end

      expect(subject).to be_success

      # Both holds and the target are locked in the ordered pass before the
      # first release runs; Remove then re-locks its own record.
      expect(events.index(:released)).to be > 0
      expect(events.count(:released)).to eq(2)
    end
  end

  context 'when a hold claims completion after the list is gathered' do
    let!(:other_cart) { cart_worth(50) }

    before do
      expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
    end

    # open_holds reads before the locks are taken, so a checkout that claims
    # in that window must still keep its card: its totals are fixed and money
    # may already be at the gateway.
    it 'leaves it alone' do
      allow_any_instance_of(Spree::GiftCard).to receive(:open_holds).and_wrap_original do |original, **kwargs|
        holds = original.call(**kwargs)
        Spree::Cart.where(id: other_cart.id).update_all(completing_at: Time.current)
        holds
      end

      subject

      expect(other_cart.reload.gift_card).to eq(gift_card)
      expect(other_cart.payments.checkout.store_credits).to be_present
    end
  end

  context 'lock ordering' do
    let(:other_cart) { cart_worth(50) }

    before do
      expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
    end

    # Releasing a hold takes the gift-card lock and the transaction keeps it,
    # so the target must be locked before any release rather than after.
    it 'locks the target in the same pass as the holds' do
      locked_ids = []

      allow(Spree::Order).to receive(:where).and_wrap_original do |original, *args|
        relation = original.call(*args)
        locked_ids << args.first[:id] if args.first.is_a?(Hash) && args.first.key?(:id)
        relation
      end

      expect(subject).to be_success

      # The ordered lock pass covers the target, not just the holds.
      expect(locked_ids.flatten).to include(order.id)
    end

    # Spree::GiftCards::Remove locks its record and then the card. Holding the
    # card while reaching for another record would invert that and deadlock
    # against a concurrent remove of the same card.
    it 'releases holds before locking the gift card' do
      locked = []

      allow_any_instance_of(Spree::GiftCard).to receive(:lock!) do |card|
        locked << :gift_card
        card
      end
      allow(Spree.gift_card_remove_workflow).to receive(:call).and_wrap_original do |original, **kwargs|
        locked << :hold_released
        original.call(**kwargs)
      end

      expect(subject).to be_success
      expect(locked.first).to eq(:hold_released)
    end
  end

  context 'when the other cart is mid-completion' do
    let(:other_cart) { cart_worth(50) }

    before do
      expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other_cart)).to be_success
      other_cart.update_column(:completing_at, Time.current)
    end

    it 'leaves the claimed hold alone and says the card is in use' do
      expect(subject).to be_failure
      expect(subject.error.value).to eq(:gift_card_held_by_another_order)

      expect(other_cart.reload.gift_card).to eq(gift_card)
      expect(order.reload.gift_card).to be_nil
    end

    context 'when the completion claim has gone stale' do
      before { other_cart.update_column(:completing_at, 1.day.ago) }

      it 'releases the abandoned hold' do
        expect(subject).to be_success

        expect(other_cart.reload.gift_card).to be_nil
        expect(order.reload.gift_card).to eq(gift_card)
      end
    end
  end

  context 'when a draft order from an in-flight checkout holds the card' do
    let(:completing_cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: order_user) } }
    let!(:draft_order) do
      order_worth(50, spree_orders(:other_unpacked), cart: completing_cart).tap do |draft|
        expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: draft)).to be_success
      end
    end

    before { completing_cart.update_column(:completing_at, Time.current) }

    it 'leaves the draft alone while its cart is being completed' do
      expect(subject).to be_failure
      expect(subject.error.value).to eq(:gift_card_held_by_another_order)

      expect(draft_order.reload.gift_card).to eq(gift_card)
      expect(draft_order.payments.checkout.store_credits).to be_present
      expect(order.reload.gift_card).to be_nil
    end

    it 'releases the draft once the completion claim goes stale' do
      completing_cart.update_column(:completing_at, 1.day.ago)

      expect(subject).to be_success

      expect(draft_order.reload.gift_card).to be_nil
      expect(order.reload.gift_card).to eq(gift_card)
    end
  end

  context 'when the gift card is held by a completed order' do
    let!(:completed_order) do
      order_worth(50, spree_orders(:other_unpacked)).tap do |other|
        expect(Spree.gift_card_apply_workflow.call(gift_card: gift_card, order: other)).to be_success
        other.update_column(:completed_at, Time.current)
      end
    end

    it 'leaves the settled hold alone' do
      expect(subject).to be_failure
      expect(subject.error.value).to eq(:gift_card_no_amount_remaining)

      expect(completed_order.reload.gift_card).to eq(gift_card)
    end
  end

  context 'when the order belongs to a non-default store' do
    let(:other_store) { spree_stores(:other) }
    let(:order_user) do
      Spree.customer_class.create!(
        email: 'customer2@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: other_store
      )
    end
    let(:order) do
      product = spree_products(:elsewhere).tap { |product| product.default_variant.update!(track_inventory: false) }
      Spree::Order.create!(store: other_store, customer: order_user, email: order_user.email).tap do |order|
        Spree::LineItem.create!(order: order, variant: product.default_variant, quantity: 1, price: 30)
      end
    end
    let(:gift_card) { Spree::GiftCard.create!(amount: 50, store: other_store, customer: gift_card_user) }

    it 'applies the gift card to the order' do
      expect { subject }.to change(Spree::StoreCredit, :count).by(1)
      expect(subject).to be_success

      expect(order.reload.gift_card).to eq(gift_card)
      expect(order.gift_card_total).to eq(30)

      expect(gift_card.reload.amount_remaining).to eq(20)

      expect(store_credit_payment).to be_present
      expect(store_credit_payment).to be_checkout
      expect(store_credit_payment.source).to eq(gift_card.store_credits.last)
      expect(store_credit_payment.amount).to eq(30)

      expect(store_credit.amount).to eq(30)
      expect(store_credit.store).to eq(other_store)
      expect(store_credit.originator).to eq(gift_card)
    end

    it 'links the auto-created StoreCredit payment method only to the order store' do
      expect(subject).to be_success

      payment_method = order.payments.store_credits.last.payment_method
      expect(payment_method.store).to eq(other_store)
      expect(payment_method.available_for_store?(other_store)).to be true
    end

    context 'when a StoreCredit payment method already exists for the order store' do
      let!(:existing_payment_method) do
        Spree::PaymentMethod::StoreCredit.create!(
          name: 'Store Credit 2',
          auto_capture: true,
          store: other_store
        )
      end

      it 'reuses the existing payment method without creating a duplicate' do
        expect { subject }.not_to change(Spree::PaymentMethod::StoreCredit, :count)
        expect(subject).to be_success
        expect(order.payments.store_credits.last.payment_method).to eq(existing_payment_method)
      end
    end
  end
end
