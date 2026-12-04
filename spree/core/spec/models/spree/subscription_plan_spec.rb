require 'spec_helper'

module Spree
  describe SubscriptionPlan, type: :model do
    let(:store) { Spree::Store.default }

    it_behaves_like 'metadata'

    it 'carries a splan prefixed id' do
      expect(create(:subscription_plan).prefixed_id).to start_with('splan_')
    end

    it 'prepares a cycle no earlier than the shortest interval allows' do
      expect(build(:subscription_plan, interval_unit: 'week', lead_days: 7)).not_to be_valid
      expect(build(:subscription_plan, interval_unit: 'week', interval_count: 2, lead_days: 7)).to be_valid
      expect(build(:subscription_plan, interval_unit: 'month', lead_days: 27)).to be_valid
    end

    describe 'soft delete' do
      it 'keeps the plan readable from its subscriptions' do
        subscription = create(:subscription, store: store)
        subscription.subscription_plan.destroy!

        expect(subscription.reload.subscription_plan).to be_present
        expect(Spree::SubscriptionPlan.where(id: subscription.subscription_plan_id)).to be_empty
      end
    end

    describe Spree::SubscriptionPlanProduct do
      it 'refuses a product from another store' do
        plan = create(:subscription_plan, store: store)
        other_product = create(:product, store: create(:store))

        join = build(:subscription_plan_product, subscription_plan: plan, product: other_product)

        expect(join).not_to be_valid
        expect(join.errors[:product]).to be_present
      end
    end
  end
end
