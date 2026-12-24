require 'spec_helper'

module Spree
  describe Orders::Approve do
    use_record_fixtures

    subject { described_class }

    let(:order) { spree_orders(:placed).tap { |order| order.update!(considered_risky: true) } }
    let(:user) { spree_admin_users(:admin) }

    let(:result) { subject.call(order: order, approver: user) }

    shared_examples 'approves order' do
      it { expect(result).to be_success }
      it { expect(result.value).to eq(order) }
      it { expect { result }.to change(order, :considered_risky).to(false) }
      it { expect { result }.to change { order.reload.approved_at }.from(nil) }
    end

    context 'with approver passed' do
      it_behaves_like 'approves order'

      it { expect { result }.to change(order, :approver).to(user) }

      it 'records which kind of actor it was' do
        result

        expect(order.reload.approver_type).to eq(Spree.admin_user_class.to_s)
      end
    end

    # The point of polymorphic actors: an integration approving through a
    # secret key is recorded as the key, not silently as whichever admin user
    # shares that numeric id.
    context 'when an API key approved it' do
      let(:user) { Spree::ApiKey.create!(name: 'API key 1', server_side: false, key_type: 'secret', scopes: ['write_all']) }

      it_behaves_like 'approves order'

      it 'records the key' do
        result

        expect(order.reload.approver).to eq(user)
        expect(order.approver_type).to eq('Spree::ApiKey')
      end
    end

    context 'without approver passed' do
      let(:user) { nil }

      it_behaves_like 'approves order'
    end

    it 'publishes order.approved' do
      expect(order).to receive(:publish_event).with('order.approved')

      result
    end
  end
end
