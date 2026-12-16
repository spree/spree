require 'spec_helper'

describe Spree::Promotion::Rules::FirstOrder, type: :model do
  let(:store) { @default_store }
  let(:rule) { described_class.new }
  let(:user) { create(:user) }

  context 'without a user or email' do
    let(:order) { create(:order, store: store, email: nil, customer: nil) }

    it { expect(rule).not_to be_eligible(order) }

    it 'sets an error message' do
      rule.eligible?(order)
      expect(rule.eligibility_errors.full_messages.first).
        to eq 'You need to login or provide your email before applying this coupon code.'
    end
  end

  context 'for a cart while another of the customer\'s checkouts is being completed' do
    let(:cart) { create(:cart, store: store, customer: user) }

    before do
      create(:order, store: store, customer: user, cart: create(:cart, store: store), status: 'draft', completed_at: nil)
    end

    it { expect(rule).not_to be_eligible(cart) }

    it 'refuses a staff draft for the same customer too' do
      order = create(:order, store: store, customer: user, status: 'draft')
      expect(rule).not_to be_eligible(order)
    end

    it "does not count the order's own checkout against it" do
      checkout = Spree::Order.find_by(customer: user)
      expect(rule).to be_eligible(checkout)
    end
  end

  context 'first order' do
    context 'for a signed user' do
      let(:order) { create(:order, store: store, customer: user) }

      context 'with no completed orders' do
        specify do
          allow(order).to receive_messages(user: user)
          expect(rule).to be_eligible(order)
        end

        it 'is eligible when user passed in payload data' do
          expect(rule).to be_eligible(order, user: user)
        end
      end

      context 'with completed orders' do
        let(:order) { create(:completed_order_with_totals, store: store, customer: user) }

        it 'is eligible when checked against first completed order' do
          expect(rule).to be_eligible(order)
        end

        context 'with another order' do
          before do
            create(:completed_order_with_totals, customer: user, store: store)
          end

          it { expect(rule).not_to be_eligible(order) }

          it 'sets an error message' do
            rule.eligible?(order)
            expect(rule.eligibility_errors.full_messages.first).
              to eq 'This coupon code can only be applied to your first order.'
          end
        end
      end
    end

    context 'for a guest user' do
      let(:email) { 'user@spreecommerce.org' }

      let(:order) { create(:order, store: store, email: email, customer: nil) }

      context 'with no other orders' do
        it { expect(rule).to be_eligible(order) }
      end

      context 'with another order' do
        before { create(:completed_order_with_totals, email: email, store: store, customer: nil) }

        it { expect(rule).not_to be_eligible(order) }

        it 'sets an error message' do
          rule.eligible?(order)
          expect(rule.eligibility_errors.full_messages.first).
            to eq 'This coupon code can only be applied to your first order.'
        end
      end
    end
  end
end
