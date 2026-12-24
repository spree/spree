require 'spec_helper'

describe 'StoreCreditEvent' do
  use_record_fixtures

  describe '#display_amount' do
    subject do
      Spree::StoreCreditEvent.create!(
        store_credit: create_store_credit(customer: spree_customers(:jane), amount: 150),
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
        store_credit: create_store_credit(customer: spree_customers(:jane), amount: 150),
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
        store_credit: create_store_credit(customer: spree_customers(:jane), amount: 150),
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
end
