require 'spec_helper'

describe Spree::Promotion::Rules::OneUsePerUser, type: :model do
  let(:rule) { described_class.new }

  describe '#eligible?(order)' do
    subject { rule.eligible?(order) }

    let(:order) { double Spree::Order, customer: customer }
    let(:customer) { double Spree.customer_class }
    let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }
    let(:used_by) { false }

    before do
      rule.promotion = promotion
      allow(promotion).to receive_messages used_by?: used_by
    end

    context 'when the order is assigned to a user' do
      context 'when the user has used this promotion before' do
        let(:used_by) { true }

        it { is_expected.to be false }
        it 'sets an error message' do
          subject
          expect(rule.eligibility_errors.full_messages.first).
            to eq 'This coupon code can only be used once per user.'
        end
      end

      context 'when the user has not used this promotion before' do
        it { is_expected.to be true }
      end
    end

    context 'when the order is not assigned to a user' do
      let(:customer) { nil }

      it { is_expected.to be false }
      it 'sets an error message' do
        subject
        expect(rule.eligibility_errors.full_messages.first).
          to eq 'You need to login before applying this coupon code.'
      end
    end
  end
end
