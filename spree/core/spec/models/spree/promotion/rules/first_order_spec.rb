require 'spec_helper'

describe Spree::Promotion::Rules::FirstOrder, type: :model do
  use_record_fixtures

  let(:rule) { described_class.new }
  let(:user) { spree_customers(:jane) }

  context 'without a user or email' do
    let(:order) { spree_orders(:empty).tap { |order| order.update!(email: nil, customer: nil) } }

    it { expect(rule).not_to be_eligible(order) }

    it 'sets an error message' do
      rule.eligible?(order)
      expect(rule.eligibility_errors.full_messages.first).
        to eq 'You need to login or provide your email before applying this coupon code.'
    end
  end

  context 'for a cart while another of the customer\'s checkouts is being completed' do
    let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: user) } }

    before do
      spree_orders(:empty).update!(customer: user, cart: spree_carts(:other_empty))
    end

    it { expect(rule).not_to be_eligible(cart) }

    it 'refuses a staff draft for the same customer too' do
      order = spree_orders(:other_empty).tap { |order| order.update!(customer: user) }
      expect(rule).not_to be_eligible(order)
    end

    it "does not count the order's own checkout against it" do
      checkout = Spree::Order.find_by(customer: user)
      expect(rule).to be_eligible(checkout)
    end
  end

  context 'first order' do
    context 'for a signed user' do
      let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user) } }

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
        let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }

        it 'is eligible when checked against first completed order' do
          expect(rule).to be_eligible(order)
        end

        context 'with another order' do
          before do
            spree_orders(:other_placed).tap { |order| order.update!(customer: user) }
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

      let(:order) { spree_orders(:empty).tap { |order| order.update!(email: email, customer: nil) } }

      context 'with no other orders' do
        it { expect(rule).to be_eligible(order) }
      end

      context 'with another order' do
        before { spree_orders(:placed).tap { |order| order.update!(email: email, customer: nil) } }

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
