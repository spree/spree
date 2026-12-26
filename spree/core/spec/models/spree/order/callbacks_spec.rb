require 'spec_helper'

describe Spree::Order, type: :model do
  use_record_fixtures

  let(:order) { Spree::Order.new(customer: spree_customers(:jane)) }

  context '#save' do
    context 'when associated with a registered user' do
      let(:user) { double(:user, email: 'test@example.com') }

      before do
        allow(order).to receive_messages customer: user
      end

      it 'assigns the email address of the user' do
        order.run_callbacks(:create)
        expect(order.email).to eq(user.email)
      end
    end
  end

  context 'as a draft' do
    it 'does not validate email address' do
      order.email = nil
      order.valid?
      expect(order.errors).to be_empty
    end
  end
end
