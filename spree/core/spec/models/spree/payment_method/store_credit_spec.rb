require 'spec_helper'

describe Spree::PaymentMethod::StoreCredit do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 100) } }
  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      amount: 45.75,
      response_code: 'BGS-1',
      order: order
    )
  end
  let(:gateway_options) { payment.gateway_options }

  def money(amount)
    Spree::Money.new(BigDecimal(amount.to_s), currency: 'USD')
  end

  context '#authorize' do
    subject do
      described_class.new.authorize(auth_amount, store_credit, gateway_options)
    end

    let(:auth_amount) { money(store_credit.amount_remaining) }
    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store
      )
    end
    let(:gateway_options) { super().merge(originator: originator) }
    let(:originator) { nil }

    context 'without an invalid store credit' do
      let(:store_credit) { nil }
      let(:auth_amount) { money(10) }

      it 'declines an unknown store credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.unable_to_find')
      end
    end

    context 'with insuffient funds' do
      let(:auth_amount) { money(store_credit.amount_remaining + BigDecimal('0.01')) }

      it 'declines a store credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.insufficient_funds')
      end
    end

    context 'when the currency does not match the order currency' do
      let(:store_credit) do
        Spree::StoreCredit.create!(
          customer: spree_customers(:sam),
          amount: 150,
          created_by: spree_admin_users(:admin),
          currency: 'AUD'
        )
      end

      it 'declines the credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.currency_mismatch')
      end
    end

    context 'with a valid request' do
      it 'authorizes a valid store credit' do
        expect(subject.success?).to be true
        expect(subject.authorization).not_to be_nil
      end

      context 'with an originator' do
        let(:originator) { double('originator') }

        it 'passes the originator' do
          expect_any_instance_of(Spree::StoreCredit).to receive(:authorize).
            with(anything, anything, action_originator: originator)
          subject
        end
      end
    end
  end

  context '#capture' do
    subject do
      described_class.new.capture(money(capture_amount), auth_code, gateway_options)
    end

    let(:capture_amount) { BigDecimal('10') }
    let(:auth_code) { auth_event.authorization_code }
    let(:gateway_options) { super().merge(originator: originator) }

    let(:authorized_amount) { capture_amount }
    let(:auth_event) do
      Spree::StoreCreditEvent.create!(
        action: Spree::StoreCredit::AUTHORIZE_ACTION,
        authorization_code: '1-SC-20140602164814476128',
        store_credit: store_credit,
        amount: authorized_amount
      )
    end
    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount_authorized: authorized_amount,
        store: store
      )
    end
    let(:originator) { nil }

    context 'with an invalid auth code' do
      let(:auth_code) { -1 }

      it 'declines an unknown store credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.unable_to_find')
      end
    end

    context 'when unable to authorize the amount' do
      let(:authorized_amount) { capture_amount - BigDecimal('0.01') }

      before do
        allow_any_instance_of(Spree::StoreCredit).to receive_messages(authorize: true)
      end

      it 'declines a store credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.insufficient_authorized_amount')
      end
    end

    context 'when the currency does not match the order currency' do
      let(:store_credit) do
        Spree::StoreCredit.create!(
          customer: spree_customers(:sam),
          amount: 150,
          created_by: spree_admin_users(:admin),
          currency: 'AUD',
          amount_authorized: authorized_amount,
          store: store
        )
      end

      it 'declines the credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.currency_mismatch')
      end
    end

    context 'with a valid request' do
      it 'captures the store credit' do
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.successful_action',
                                                   action: Spree::StoreCredit::CAPTURE_ACTION)
        expect(subject.success?).to be true
      end

      context 'with an originator' do
        let(:originator) { double('originator') }

        it 'passes the originator' do
          expect_any_instance_of(Spree::StoreCredit).to receive(:capture).
            with(anything, anything, anything, action_originator: originator)
          subject
        end
      end
    end
  end

  context '#void' do
    subject do
      store.payment_methods.new(type: described_class.sti_name).void(auth_code, gateway_options)
    end

    let(:auth_code) { auth_event.authorization_code }
    let(:gateway_options) { super().merge(originator: originator) }
    let(:auth_event) do
      Spree::StoreCreditEvent.create!(
        store_credit: Spree::StoreCredit.create!(
          customer: spree_customers(:jane), amount: 150, currency: 'USD',
          created_by: spree_admin_users(:admin)
        ),
        action: Spree::StoreCredit::AUTHORIZE_ACTION,
        amount: 100,
        authorization_code: '2-SC-20140602164814476128'
      )
    end
    let(:originator) { nil }

    context 'with an invalid auth code' do
      let(:auth_code) { 1 }

      it 'declines an unknown store credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.unable_to_find')
      end
    end

    context 'when the store credit is not voided successfully' do
      before { allow_any_instance_of(Spree::StoreCredit).to receive(:void).and_return false }

      it 'returns an error response' do
        expect(subject.success?).to be false
      end
    end

    it 'voids a valid store credit void request' do
      expect(subject.success?).to be true
      expect(subject.message).to include I18n.t('spree.store_credit_payment_method.successful_action',
                                                 action: Spree::StoreCredit::VOID_ACTION)
    end

    context 'with an originator' do
      let(:originator) { double('originator') }

      it 'passes the originator' do
        expect_any_instance_of(Spree::StoreCredit).to receive(:void).with(anything, action_originator: originator)
        subject
      end
    end
  end

  context '#purchase' do
    it "declines a purchase if it can't find a pending credit for the correct amount" do
      amount = 100.0
      store_credit = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store
      )
      auth_code = store_credit.generate_authorization_code
      store_credit.store_credit_events.create!(action: Spree::StoreCredit::ELIGIBLE_ACTION,
                                               amount: amount,
                                               authorization_code: auth_code)
      store_credit.store_credit_events.create!(action: Spree::StoreCredit::CAPTURE_ACTION,
                                               amount: amount, authorization_code: auth_code)

      response = subject.purchase(money(amount), store_credit, gateway_options)
      expect(response.success?).to be false
      expect(response.message).to include I18n.t('spree.store_credit_payment_method.unable_to_find')
    end

    it 'captures a purchase if it can find a pending credit for the correct amount' do
      amount = 100.0
      store_credit = Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store
      )
      auth_code = store_credit.generate_authorization_code
      store_credit.store_credit_events.create!(action: Spree::StoreCredit::ELIGIBLE_ACTION,
                                               amount: amount, authorization_code: auth_code)

      response = subject.purchase(money(amount), store_credit, gateway_options)
      expect(response.success?).to be true
      expect(response.message).to include I18n.t('spree.store_credit_payment_method.successful_action',
                                                  action: Spree::StoreCredit::CAPTURE_ACTION)
    end

    it "captures under the payment's own code when a removed payment left an eligibility for the same amount" do
      amount = BigDecimal('49.99')
      store_credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        amount: 100,
        customer: order.customer
      )
      store_credit_method = Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true, store: store)
      removed = Spree::Payment.create!(order: order, source: store_credit, payment_method: store_credit_method,
                                       amount: amount, response_code: store_credit.generate_authorization_code)
      removed.invalidate!
      reapplied = Spree::Payment.create!(order: order, source: store_credit, payment_method: store_credit_method,
                                         amount: amount, response_code: store_credit.generate_authorization_code)

      response = subject.purchase(money(amount), store_credit, reapplied.gateway_options)

      expect(response.success?).to be true
      expect(response.authorization).to eq(reapplied.response_code)
    end

    it "captures under the named payment's code ahead of an older untaken eligibility for the same amount" do
      amount = BigDecimal('49.99')
      store_credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        amount: 100,
        customer: order.customer
      )
      store_credit_method = Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 2', auto_capture: true, store: store)
      store_credit.store_credit_events.create!(action: Spree::StoreCredit::ELIGIBLE_ACTION,
                                               amount: amount, authorization_code: store_credit.generate_authorization_code)
      payment = Spree::Payment.create!(order: order, source: store_credit, payment_method: store_credit_method,
                                       amount: amount, response_code: store_credit.generate_authorization_code)

      response = subject.purchase(money(amount), store_credit, payment.gateway_options)

      expect(response.success?).to be true
      expect(response.authorization).to eq(payment.response_code)
    end

    it "never captures under a removed payment's code when the options do not name a store credit payment" do
      amount = BigDecimal('49.99')
      store_credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        amount: 100,
        customer: order.customer
      )
      store_credit_method = Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 3', auto_capture: true, store: store)
      removed = Spree::Payment.create!(order: order, source: store_credit, payment_method: store_credit_method,
                                       amount: amount, response_code: store_credit.generate_authorization_code)
      removed.invalidate!
      auth_code = store_credit.generate_authorization_code
      store_credit.store_credit_events.create!(action: Spree::StoreCredit::ELIGIBLE_ACTION,
                                               amount: amount, authorization_code: auth_code)

      response = subject.purchase(money(amount), store_credit, gateway_options)

      expect(response.success?).to be true
      expect(response.authorization).to eq(auth_code)
    end
  end

  context '#credit' do
    subject do
      described_class.new.credit(money(credit_amount), auth_code, gateway_options)
    end

    let(:credit_amount) { BigDecimal('1') }
    let(:auth_code) { auth_event.authorization_code }
    let(:gateway_options) { super().merge(originator: originator) }
    let(:auth_event) do
      Spree::StoreCreditEvent.create!(
        store_credit: Spree::StoreCredit.create!(
          customer: spree_customers(:jane), amount: 150, currency: 'USD',
          created_by: spree_admin_users(:admin)
        ),
        action: Spree::StoreCredit::AUTHORIZE_ACTION,
        amount: 100,
        authorization_code: '3-SC-20140602164814476128'
      )
    end
    let(:originator) { nil }

    context 'with an invalid auth code' do
      let(:auth_code) { 1 }

      it 'declines an unknown store credit' do
        expect(subject.success?).to be false
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.unable_to_find')
      end
    end

    context "when the store credit isn't credited successfully" do
      before { allow_any_instance_of(Spree::StoreCredit).to receive_messages(credit: false) }

      it 'returns an error response' do
        expect(subject.success?).to be false
      end
    end

    context 'with a valid credit request' do
      before { allow_any_instance_of(Spree::StoreCredit).to receive_messages(credit: true) }

      it 'credits a valid store credit credit request' do
        expect(subject.success?).to be true
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.successful_action',
                                                   action: Spree::StoreCredit::CREDIT_ACTION)
      end
    end

    context 'with an originator' do
      let(:originator) { double('originator') }

      it 'passes the originator' do
        expect_any_instance_of(Spree::StoreCredit).to receive(:credit).
          with(anything, anything, anything, action_originator: originator).and_return(true)
        subject
      end
    end
  end

  context '#cancel' do
    subject do
      described_class.new.cancel(auth_code)
    end

    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount_used: captured_amount,
        store: store
      )
    end
    let(:auth_code) { '1-SC-20141111111111' }
    let(:captured_amount) { 10.0 }

    let!(:capture_event) do
      Spree::StoreCreditEvent.create!(
        action: Spree::StoreCredit::CAPTURE_ACTION,
        authorization_code: auth_code,
        amount: captured_amount,
        store_credit: store_credit
      )
    end

    context 'store credit event found' do
      it 'creates a store credit for the same amount that was captured' do
        expect_any_instance_of(Spree::StoreCredit).to receive(:credit).
          with(captured_amount, auth_code, store_credit.currency).and_return(true)
        subject
      end

      it 'returns a valid store credit cancel request' do
        expect(subject.success?).to be true
        expect(subject.message).to include I18n.t('spree.store_credit_payment_method.successful_action',
                                                   action: Spree::StoreCredit::CANCEL_ACTION)
      end

      it 'credits only what a refund has not given back already' do
        store_credit.credit(4.0, auth_code, store_credit.currency)

        expect(subject.success?).to be true
        expect(store_credit.reload.amount_used).to eq(0)
      end

      # A credit to a new allocation records its event under the same code;
      # the cancel must still find the store credit that was captured.
      it 'gives back the rest of a capture partly refunded to a new allocation' do
        Spree::Config[:credit_to_new_allocation] = true
        store_credit.credit(4.0, auth_code, store_credit.currency)

        expect(subject.success?).to be true
        expect(Spree::StoreCredit.where.not(id: store_credit.id).sum(:amount)).to eq(captured_amount)
      end

      it 'succeeds without crediting again once the whole capture was refunded' do
        store_credit.credit(captured_amount, auth_code, store_credit.currency)

        expect(subject.success?).to be true
        expect(store_credit.reload.amount_used).to eq(0)
      end
    end

    context 'when the capture authorized less than it held' do
      let(:gift_card) { Spree::GiftCard.create!(amount: 100, amount_used: 100, status: :redeemed, redeemed_at: Time.current, store: store) }
      let(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: nil,
          amount: 100,
          amount_used: captured_amount,
          amount_authorized: 100 - captured_amount,
          originator: gift_card
        )
      end

      before do
        Spree::StoreCreditEvent.create!(
          action: Spree::StoreCredit::AUTHORIZE_ACTION,
          store_credit: store_credit,
          authorization_code: auth_code,
          amount: 100
        )
      end

      it 'releases the rest of the authorization back to the gift card too' do
        expect(subject.success?).to be true
        expect(store_credit.reload.amount_authorized).to eq(0)
        expect(store_credit.amount_used).to eq(0)
        expect(gift_card.reload.amount_used).to eq(0)
      end
    end

    # Cancelling an order must not stop halfway over a payment whose record is
    # missing: the payment is voided and the gap reported for staff.
    context 'store credit event not found' do
      subject do
        described_class.new.cancel('INVALID')
      end

      it 'succeeds and reports the missing store credit' do
        expect(Rails.error).to receive(:report).with(an_instance_of(Spree::Core::GatewayError), hash_including(handled: true))

        expect(subject.success?).to be true
      end
    end
  end

  describe '#available_for_order?' do
    let!(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 4', auto_capture: true) }

    context 'when user have store credits' do
      let(:store) { @default_store }
      let!(:user_with_store_credits) { spree_customers(:jane) }
      let!(:store_credit) do
        Spree::StoreCredit.create!(
          amount: 150,
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          customer: user_with_store_credits,
          store: store
        )
      end
      let!(:order_with_store_credit) { spree_orders(:empty).tap { |order| order.update!(customer: user_with_store_credits) } }

      it { expect(store_credit_payment_method.available_for_order?(order_with_store_credit)).to be true }
    end

    context "when user don't store credits" do
      let!(:user_without_store_credits) { spree_customers(:jane) }
      let!(:order_without_store_credit) { spree_orders(:empty).tap { |order| order.update!(customer: user_without_store_credits) } }

      it { expect(store_credit_payment_method.available_for_order?(order_without_store_credit)).to be false }
    end

    context 'when order has a gift card' do
      let(:order) { Spree::Order.new(customer: spree_customers(:jane), store: store, gift_card: gift_card) }
      let(:gift_card) { Spree::GiftCard.create!(amount: 10) }

      it { expect(store_credit_payment_method.available_for_order?(order)).to be true }
    end
  end

  describe '#source_required?' do
    let(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 5', auto_capture: true) }

    it { expect(store_credit_payment_method.source_required?).to be true }
  end

  describe '#payment_source_class' do
    let(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 6', auto_capture: true) }

    it { expect(store_credit_payment_method.payment_source_class).to eq(Spree::StoreCredit) }
  end

  describe '#can_void?' do
    let(:store_credit_payment_method) { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 7', auto_capture: true) }

    it 'allows a pending payment' do
      expect(store_credit_payment_method.can_void?(Spree::Payment.new(status: 'pending'))).to be true
    end

    it 'allows a checkout payment while the order is incomplete' do
      payment = Spree::Payment.new(status: 'checkout', order: Spree::Order.new(completed_at: nil))

      expect(store_credit_payment_method.can_void?(payment)).to be true
    end

    it 'allows a checkout payment held by a cart, with no order' do
      payment = Spree::Payment.new(status: 'checkout', cart: Spree::Cart.new)

      expect(store_credit_payment_method.can_void?(payment)).to be true
    end

    it 'refuses a checkout payment once the order is complete' do
      payment = Spree::Payment.new(status: 'checkout', order: Spree::Order.new(completed_at: Time.current))

      expect(store_credit_payment_method.can_void?(payment)).to be false
    end

    it 'refuses a completed payment' do
      expect(store_credit_payment_method.can_void?(Spree::Payment.new(status: 'completed'))).to be false
    end
  end
end
