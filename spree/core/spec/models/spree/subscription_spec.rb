require 'spec_helper'

module Spree
  describe Subscription, type: :model do
    let(:store) { Spree::Store.default }

    it_behaves_like 'metadata'

    describe 'defaults' do
      subject(:subscription) { create(:subscription, store: store) }

      it 'opens active, with a subscr prefixed id and a SUB number from the store sequence' do
        expect(subscription).to be_active
        expect(subscription.prefixed_id).to start_with('subscr_')
        expect(subscription.number).to match(/\ASUB\d+\z/)
        expect(create(:subscription, store: store).number).not_to eq(subscription.number)
      end
    end

    describe 'validations' do
      it 'refuses a plan from another store' do
        subscription = build(:subscription, store: store, subscription_plan: create(:subscription_plan, store: create(:store)))

        expect(subscription).not_to be_valid
        expect(subscription.errors[:subscription_plan]).to be_present
      end

      it "takes only the customer's own saved card for the subscription's payment method" do
        subscription = build(:subscription, store: store)
        card = create(:credit_card, customer: subscription.customer)
        subscription.payment_method = card.payment_method

        subscription.payment_source = create(:credit_card, customer: create(:customer), payment_method: card.payment_method)
        expect(subscription).not_to be_valid
        expect(subscription.errors[:payment_source]).to be_present

        subscription.payment_source = create(:credit_card, customer: subscription.customer)
        expect(subscription).not_to be_valid

        subscription.payment_source = create(:order, customer: subscription.customer)
        expect(subscription).not_to be_valid

        subscription.payment_source = card
        expect(subscription).to be_valid

        deleted_card = create(:credit_card, customer: subscription.customer, payment_method: card.payment_method)
        deleted_card.destroy!
        subscription.assign_attributes(payment_source_type: 'Spree::CreditCard', payment_source_id: deleted_card.id)
        expect(subscription).not_to be_valid
      end

      it 'refuses a currency change while items are priced in the old currency' do
        subscription = create(:subscription, store: store)
        create(:subscription_item, subscription: subscription)

        expect(subscription.update(currency: 'EUR')).to be(false)
        expect(subscription.errors[:currency]).to be_present
      end

      it 'refuses an address book entry instead of a snapshot' do
        subscription = build(:subscription, store: store)
        subscription.ship_address = create(:address, customer: subscription.customer)

        expect(subscription).not_to be_valid
        expect(subscription.errors[:ship_address]).to be_present
      end
    end

    describe 'deletion' do
      it 'stops its customer being destroyed, with a reason' do
        customer = create(:subscription, store: store).customer

        expect(customer.can_be_deleted?).to be(false)
        expect { customer.destroy }.to raise_error(Spree::Core::DestroyWithOrdersError, /subscriptions/)
      end

      it 'is refused once a cycle has billed, and allowed while none has' do
        subscription = create(:subscription, store: store)
        cycle = create(:subscription_cycle, subscription: subscription)

        cycle.update!(order: create(:order, store: store))
        expect(subscription.destroy).to be(false)
        expect(subscription.errors[:base].first).to include('billed a renewal')
        expect(cycle.reload).to be_present

        cycle.update!(order: nil)
        expect(subscription.reload.destroy).to be_truthy
        expect(Spree::SubscriptionCycle.exists?(cycle.id)).to be(false)
      end

      it 'stops its store being deleted' do
        other_store = create(:store)
        create(:subscription, store: other_store)

        expect(other_store.destroy).to be(false)
        expect(other_store.reload.deleted_at).to be_nil
      end
    end
  end
end
