require 'spec_helper'

module Spree
  describe SubscriptionCycle, type: :model do
    let(:store) { Spree::Store.default }
    let(:subscription) { create(:subscription, store: store) }

    it 'opens scheduled with a subcyc prefixed id' do
      cycle = create(:subscription_cycle, subscription: subscription)

      expect(cycle).to be_scheduled
      expect(cycle.prefixed_id).to start_with('subcyc_')
    end

    describe 'due scopes' do
      let(:now) { Time.current }
      let(:past_due) { create(:subscription, store: store, status: 'past_due') }
      let(:active) { create(:subscription, store: store) }
      let(:paused) { create(:subscription, store: store, status: 'paused') }

      let!(:due) { create(:subscription_cycle, subscription: active, scheduled_at: 1.minute.ago) }
      let!(:prepared_due) do
        create(:subscription_cycle, subscription: active, status: 'prepared', scheduled_at: 1.hour.ago)
      end
      let!(:not_yet_due) { create(:subscription_cycle, subscription: active, scheduled_at: 1.day.from_now) }
      let!(:on_paused) { create(:subscription_cycle, subscription: paused, scheduled_at: 1.minute.ago) }
      let!(:to_prepare) do
        create(:subscription_cycle, subscription: active, scheduled_at: 2.days.from_now, prepare_at: 1.minute.ago)
      end
      let!(:retry_due) do
        create(:subscription_cycle, subscription: past_due, status: 'retrying', next_attempt_at: 1.minute.ago)
      end
      let!(:retry_on_paused) do
        create(:subscription_cycle, subscription: paused, status: 'retrying', next_attempt_at: 1.minute.ago)
      end
      let!(:retry_later) do
        create(:subscription_cycle, subscription: past_due, status: 'retrying', next_attempt_at: 1.day.from_now)
      end

      it 'finds scheduled and prepared cycles whose charge is due, on active subscriptions only' do
        expect(described_class.due_for_renewal(now)).to contain_exactly(due, prepared_due)
      end

      it 'finds scheduled cycles whose draft order should be prepared' do
        expect(described_class.due_for_preparation(now)).to contain_exactly(to_prepare)
      end

      it 'finds retries whose next attempt has come, on past-due subscriptions only' do
        expect(described_class.due_for_retry(now)).to contain_exactly(retry_due)
      end
    end
  end
end
