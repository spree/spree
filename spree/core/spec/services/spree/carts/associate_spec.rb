require 'spec_helper'

module Spree
  describe Carts::Associate do
    use_record_fixtures

    subject { described_class.call(guest_cart: cart, customer: user) }

    let(:user) { spree_customers(:jane) }

    context 'when a guest cart is given' do
      let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: nil) } }

      it 'assigns the cart to the user and takes over the email' do
        expect(subject).to be_success
        expect(cart.reload.customer).to eq(user)
        expect(cart.email).to eq(user.email)
      end

      it 'leaves a cart whose token was replaced after it was loaded' do
        Spree::Cart.where(id: cart.id).update_all(token: 'replaced-token')

        expect(subject).to be_failure
        expect(cart.reload.customer).to be_nil
      end

      it 'copies valid saved default addresses, gated on physical delivery' do
        user.update!(bill_address: Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '1 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user
        ), ship_address: Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '2 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user
        ))
        cart_with_items = spree_carts(:filled).tap { |cart| cart.update!(customer: nil) }

        described_class.call(guest_cart: cart_with_items, customer: user)

        expect(cart_with_items.reload.bill_address_id).to eq(user.bill_address_id)
        expect(cart_with_items.ship_address_id).to eq(user.ship_address_id)
      end

      it 'never copies an invalid saved default address' do
        invalid_address = Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '3 Lovely Street',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          city: nil
        )
        invalid_address.save(validate: false)
        user.update_columns(bill_address_id: invalid_address.id)

        expect(subject).to be_success
        expect(cart.reload.bill_address_id).to be_nil
      end

      it "skips a saved ship address the cart's market does not sell to" do
        user.update!(ship_address: Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '5 Lovely Street',
          city: 'Berlin',
          country_code: 'DE',
          postal_code: '10115',
          phone: '555-555-0199',
          owner: user
        ))
        cart_with_items = spree_carts(:filled).tap { |cart| cart.update!(customer: nil) }

        described_class.call(guest_cart: cart_with_items, customer: user)

        expect(cart_with_items.reload.ship_address_id).to be_nil
      end

      it 'skips the ship address when no physical delivery is required' do
        user.update!(ship_address: Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '4 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user
        ))

        expect(subject).to be_success
        expect(cart.reload.ship_address_id).to be_nil
      end
    end

    context 'when an already assigned cart is given' do
      let(:assigned_user) { spree_customers(:sam) }
      let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: assigned_user) } }

      it 'reassigns the cart to the new user' do
        expect(subject).to be_success
        expect(cart.reload.customer).to eq(user)
      end

      context 'with guest_only: true' do
        subject { described_class.call(guest_cart: cart, customer: user, guest_only: true) }

        it 'returns failure' do
          expect(subject).to be_failure
          expect(cart.reload.customer).to eq(assigned_user)
        end
      end
    end

    context 'when a guest order is given' do
      let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: nil) } }

      # Explicitly covers the Order owner path — the service persists via
      # update_all (raw columns, no alias), keyed off customer_id for both types.
      it 'assigns the order to the customer' do
        result = described_class.call(guest_cart: order, customer: user)

        expect(result).to be_success
        expect(order.reload.customer).to eq(user)
      end
    end

    context 'with the deprecated user: keyword' do
      let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: nil) } }

      it 'warns and still assigns the customer' do
        expect(Spree::Deprecation).to receive(:warn).at_least(:once)

        described_class.call(guest_cart: cart, user: user)

        expect(cart.reload.customer).to eq(user)
      end
    end
  end
end
