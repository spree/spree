require 'spec_helper'

describe Spree::Order, type: :model do
  use_record_fixtures

  let!(:store) { @default_store }
  let(:order) { Spree::Order.new(customer: spree_customers(:jane), store: store, accept_marketing: accept_marketing) }
  let(:country) { store.default_country || Spree::Country.by_iso('FR') }
  let(:accept_marketing) { false }
  let!(:state) { country.states.first || Spree::State.new(abbr: 'NY', name: 'New York', country_code: country.iso) }

  describe '#assign_default_addresses!' do
    let(:default_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        state_code: state.abbr
      )
    end
    let(:order) { spree_orders(:empty).tap { |order| order.update!(ship_address: nil, bill_address: nil, customer: user) } }

    shared_examples 'it cloned the default address' do
      it do
        order.assign_default_addresses!
        order.save!
        order.reload

        default_attributes = default_address.attributes
        order_attributes = order.send("#{address_kind}_address".to_sym).try(:attributes) || {}
        expect(order_attributes.except('id', 'created_at', 'updated_at')).to eql(default_attributes.except('id', 'created_at', 'updated_at'))
      end
    end

    it_behaves_like 'it cloned the default address' do
      let(:user) do
        Spree.customer_class.create!(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          ship_address: default_address
        )
      end
      let(:address_kind) { 'ship' }
    end

    it_behaves_like 'it cloned the default address' do
      let(:user) do
        Spree.customer_class.create!(
          email: 'customer2@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          bill_address: default_address
        )
      end
      let(:address_kind) { 'bill' }
    end

    it "doesn't raise an error if the default address is invalid" do
      order = spree_orders(:other_empty).tap { |order| order.update!(ship_address: nil, bill_address: nil) }
      order.customer = Spree.customer_class.new(
        email: 'customer3@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        ship_address: Spree::Address.new(first_name: 'John', last_name: 'Doe', address1: '2 Lovely Street', country_code: 'US', state_code: 'NY',
                                         postal_code: '10118', company: 'Company', phone: '555-555-0199', city: nil),
        bill_address: Spree::Address.new(first_name: 'John', last_name: 'Doe', address1: '3 Lovely Street', country_code: 'US', state_code: 'NY',
                                         postal_code: '10118', company: 'Company', phone: '555-555-0199', city: nil)
      )

      expect { order.assign_default_addresses! }.not_to raise_error
    end
  end

  describe 'completion side effects' do
    let(:order) do
      spree_orders(:draft).tap { |order| order.update!(customer: user, email: email, accept_marketing: accept_marketing) }
    end
    let(:user) { spree_customers(:sam) }
    let(:email) { user.email }

    describe 'newsletter subscription' do
      context 'when newsletter is accepted for the order' do
        let(:accept_marketing) { true }

        it 'subscribes to newsletter', :events do
          expect(Spree::NewsletterSubscriber).to receive(:subscribe).with(email: order.email, customer: order.customer, store: order.store)
          Spree.order_complete_workflow.call(order: order, payment_pending: true)
        end
      end

      context 'when newsletter is not accepted for the order' do
        let(:accept_marketing) { false }

        it 'does not subscribe to newsletter', :events do
          expect(Spree::NewsletterSubscriber).not_to receive(:subscribe)
          Spree.order_complete_workflow.call(order: order, payment_pending: true)
        end
      end
    end

    context 'when gift card is present' do
      let(:gift_card) { Spree::GiftCard.create!(amount: order.total, store: store) }

      before do
        order.recalculate_totals!
        order.apply_gift_card(gift_card)
      end

      it 'redeems the gift card' do
        expect(gift_card.redeemed_at).to be_nil
        expect { Spree.order_complete_workflow.call(order: order, payment_pending: true) }.to change { gift_card.reload.status }.from('active').to('redeemed')
        expect(gift_card.amount_used).to eq(order.total)
        expect(gift_card.amount_remaining).to eq(0)
        expect(gift_card.redeemed_at).to be_present
      end

      context 'when gift card has amount bigger than order total' do
        let(:gift_card) { Spree::GiftCard.create!(amount: order.total + 1, store: store) }

        it 'partially redeems the gift card' do
          expect { Spree.order_complete_workflow.call(order: order, payment_pending: true) }.to change { gift_card.reload.status }.from('active').to('partially_redeemed')
          expect(gift_card.amount_used).to eq(order.total)
          expect(gift_card.amount_remaining).to eq(1)
          expect(gift_card.redeemed_at).to be_nil
        end
      end
    end

    context 'when user is not present' do
      let(:user) { nil }
      let(:email) { 'new@customer.com' }

      context 'with signup_for_an_account set to true' do
        before do
          order.update_column(:signup_for_an_account, true)
        end

        it 'creates a new user', :events do
          expect { Spree.order_complete_workflow.call(order: order, payment_pending: true) }.to change { Spree.customer_class.count }.by(1)
          # The subscriber attaches the user on its own loaded instance.
          expect(order.reload.customer).to be_present
          expect(order.customer.email).to eq(order.email)
        end
      end

      context 'with signup_for_an_account set to false' do
        before do
          order.update_column(:signup_for_an_account, false)
        end

        it 'does not create a new user', :events do
          expect { Spree.order_complete_workflow.call(order: order, payment_pending: true) }.not_to change { Spree.customer_class.count }
        end
      end
    end
  end
end
