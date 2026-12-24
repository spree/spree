require 'spec_helper'

describe 'StoreCreditEvent' do
  use_record_fixtures

  describe '#display_amount' do
    subject do
      Spree::StoreCreditEvent.create!(
        store_credit: Spree::StoreCredit.create!(
          customer: spree_customers(:jane), amount: 150, currency: 'USD',
          created_by: spree_admin_users(:admin)
        ),
        action: Spree::StoreCredit::AUTHORIZE_ACTION,
        authorization_code: '1-SC-20140602164814476128',
        amount: event_amount
      )
    end

    let(:event_amount) { 120.0 }

    it 'uses the events amount attribute' do
      expect(subject.display_amount).to eq Spree::Money.new(event_amount, currency: subject.currency)
    end
  end

  describe '#display_user_total_amount' do
    subject do
      Spree::StoreCreditEvent.create!(
        store_credit: Spree::StoreCredit.create!(
          customer: spree_customers(:jane), amount: 150, currency: 'USD',
          created_by: spree_admin_users(:admin)
        ),
        action: Spree::StoreCredit::AUTHORIZE_ACTION,
        amount: 100,
        authorization_code: '2-SC-20140602164814476128',
        user_total_amount: user_total_amount
      )
    end

    let(:user_total_amount) { 300.0 }

    it 'uses the events user_total_amount attribute' do
      amount = Spree::Money.new(user_total_amount, currency: subject.currency)
      expect(subject.display_user_total_amount).to eq amount
    end
  end

  describe '#display_action' do
    subject do
      Spree::StoreCreditEvent.create!(
        store_credit: Spree::StoreCredit.create!(
          customer: spree_customers(:jane), amount: 150, currency: 'USD',
          created_by: spree_admin_users(:admin)
        ),
        amount: 100,
        authorization_code: '3-SC-20140602164814476128',
        action: action
      )
    end

    context 'capture event' do
      let(:action) { Spree::StoreCredit::CAPTURE_ACTION }

      it 'returns used' do
        expect(subject.display_action).to eq I18n.t('spree.store_credit.captured')
      end
    end

    context 'authorize event' do
      let(:action) { Spree::StoreCredit::AUTHORIZE_ACTION }

      it 'returns authorized' do
        expect(subject.display_action).to eq I18n.t('spree.store_credit.authorized')
      end
    end

    context 'allocation event' do
      let(:action) { Spree::StoreCredit::ALLOCATION_ACTION }

      it 'returns added' do
        expect(subject.display_action).to eq I18n.t('spree.store_credit.allocated')
      end
    end

    context 'void event' do
      let(:action) { Spree::StoreCredit::VOID_ACTION }

      it 'returns credit' do
        expect(subject.display_action).to eq I18n.t('spree.store_credit.credit')
      end
    end

    context 'credit event' do
      let(:action) { Spree::StoreCredit::CREDIT_ACTION }

      it 'returns credit' do
        expect(subject.display_action).to eq I18n.t('spree.store_credit.credit')
      end
    end
  end

  describe '#order' do
    let(:store) { @default_store }
    let(:store_credit) do
      Spree::StoreCredit.create!(
        customer: spree_customers(:jane),
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store
      )
    end

    context 'there is no associated payment with the event' do
      subject do
        Spree::StoreCreditEvent.create!(
          action: Spree::StoreCredit::AUTHORIZE_ACTION,
          amount: 100,
          authorization_code: '4-SC-20140602164814476128',
          store_credit: store_credit
        )
      end

      it 'returns nil' do
        expect(subject.order).to be_nil
      end
    end

    context 'there is an associated payment with the event' do
      subject do
        Spree::StoreCreditEvent.create!(
          amount: 100,
          action: Spree::StoreCredit::CAPTURE_ACTION,
          authorization_code: authorization_code,
          store_credit: store_credit
        )
      end

      let(:authorization_code) { '1-SC-TEST' }
      let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: store_credit.customer, total: 100) } }
      let!(:payment) do
        Spree::Payment.create!(
          order: order,
          payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit'),
          source: store_credit,
          amount: 100,
          response_code: authorization_code
        )
      end

      it 'returns the order associated with the payment' do
        expect(subject.order).to eq order
      end
    end
  end

  describe 'action predicates' do
    it 'answers true only for its own action' do
      predicates = {
        allocation?: Spree::StoreCredit::ALLOCATION_ACTION,
        credit?: Spree::StoreCredit::CREDIT_ACTION,
        captured?: Spree::StoreCredit::CAPTURE_ACTION,
        voided?: Spree::StoreCredit::VOID_ACTION,
        authorized?: Spree::StoreCredit::AUTHORIZE_ACTION
      }

      predicates.each do |predicate, own_action|
        predicates.each_value do |action|
          event = Spree::StoreCreditEvent.new(
            store_credit: Spree::StoreCredit.create!(customer: spree_customers(:jane), amount: 150, currency: 'USD',
                                                     created_by: spree_admin_users(:admin)),
            amount: 100,
            authorization_code: "#{SecureRandom.hex(3)}-SC-20140602164814476128",
            action: action
          )

          expect(event.public_send(predicate)).to be(action == own_action), "#{predicate} for #{action}"
        end
      end
    end
  end
end
