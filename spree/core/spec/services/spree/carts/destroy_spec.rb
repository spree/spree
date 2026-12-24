require 'spec_helper'

module Spree
  describe Carts::Destroy do
    use_record_fixtures

    subject { described_class.call cart: cart }

    context 'when a cart is given' do
      context 'when it can be destroyed' do
        let(:cart) do
          spree_carts(:filled).tap do |cart|
            cart.line_items.create!(variant: spree_variants(:shirt), quantity: 1, price: 10)
            cart.update!(ship_address: ship_address, bill_address: bill_address)
            cart.recalculate_totals!
          end
        end
        let!(:fulfillment) do
          cart.fulfillments.create!(stock_location: spree_stock_locations(:shop), cost: 100).tap do |fulfillment|
            cart.line_items.each do |line_item|
              fulfillment.fulfillment_items.create!(line_item: line_item, variant: line_item.variant, quantity: line_item.quantity)
            end
          end
        end
        let!(:payment) do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-1',
            amount: cart.total,
            cart: cart,
            order: nil
          )
        end
        let!(:line_item_ids) { cart.line_item_ids }
        let!(:fulfillment_ids) { cart.fulfillment_ids }
        let!(:payment_ids) { cart.payment_ids }

        let(:ship_address) { spree_addresses(:home) }
        let(:bill_address) { spree_addresses(:office) }
        let(:address_ids) { [ship_address.id, bill_address.id] }

        # recalculate_totals! caches empty association sets on
        # the cart instance before the let! rows above exist.
        before { cart.reload }

        it 'returns success' do
          expect(subject.success?).to be true
        end

        it 'voids pending payments' do
          expect_any_instance_of(Spree::Payment).to receive(:void!).exactly(cart.payments.count).times

          subject
        end

        # The cart is destroyed along with them, so the observable fact is that
        # each one was canceled on its way out rather than deleted outright.
        it 'cancels unfulfilled fulfillments' do
          statuses = []
          allow_any_instance_of(Spree::Fulfillment).to receive(:update!) do |fulfillment, attributes|
            statuses << attributes[:status]
            fulfillment.update_columns(attributes)
          end

          subject

          expect(statuses).to all(eq('canceled'))
          expect(statuses.count).to eq(1)
        end

        it 'destroys the cart' do
          expect(cart.destroyed?).not_to be true

          subject

          expect(cart.destroyed?).to be true
        end

        it 'destroys line_items, addresses, fulfillments and payments' do
          subject

          expect(Spree::LineItem.where(id: line_item_ids)).to be_empty
          expect(Spree::Fulfillment.where(id: fulfillment_ids)).to be_empty
          expect(Spree::Payment.where(id: payment_ids)).to be_empty
          expect(Spree::Address.where(id: address_ids)).to be_empty
        end

        context 'with stock reservations' do
          let(:line_item) { cart.line_items.first }
          let!(:reservation) do
            line_item.variant.stock_levels.first.update!(backorderable: false)
            line_item.variant.stock_levels.first.set_count_on_hand(10)
            Spree::StockReservation.create!(
              stock_level: line_item.variant.stock_levels.first,
              line_item: line_item,
              cart: cart,
              quantity: line_item.quantity,
              expires_at: 5.minutes.from_now
            )
          end

          it 'destroys the reservations via dependent: :destroy on the cart' do
            reservation_id = reservation.id
            subject
            expect(Spree::StockReservation.where(id: reservation_id)).to be_empty
          end
        end

        context 'when addresses are assigned to other records' do
          let!(:other_order) { spree_orders(:ready_to_ship).tap { |order| order.update!(ship_address: ship_address, bill_address: bill_address) } }

          it 'destroys the cart' do
            expect(cart.destroyed?).not_to be true

            subject

            expect(cart.destroyed?).to be true
          end

          it 'destroys line_items, fulfillments and payments, but keeps addresses' do
            subject

            expect(Spree::LineItem.where(id: line_item_ids)).to be_empty
            expect(Spree::Fulfillment.where(id: fulfillment_ids)).to be_empty
            expect(Spree::Payment.where(id: payment_ids)).to be_empty

            expect(Spree::Address.where(id: address_ids)).to contain_exactly(ship_address, bill_address)
          end
        end

        context 'when an address belongs to an address book' do
          let(:ship_address) do
            Spree::Address.create!(
              address1: '2 Lovely Street',
              city: 'New York',
              country_code: 'US',
              state_code: 'NY',
              postal_code: '10118',
              company: 'Acme Corp',
              phone: '555-555-0199',
              owner: Spree::Company.create!(name: 'Acme Corp')
            )
          end
          let(:bill_address) do
            Spree::Address.create!(
              first_name: 'John',
              last_name: 'Doe',
              address1: '1 Lovely Street',
              city: 'New York',
              country_code: 'US',
              state_code: 'NY',
              postal_code: '10118',
              company: 'Company',
              phone: '555-555-0199',
              owner: spree_customers(:jane)
            )
          end

          it 'destroys the cart but leaves the book entries in place' do
            subject

            expect(cart.destroyed?).to be true
            expect(Spree::Address.where(id: address_ids)).to contain_exactly(ship_address, bill_address)
            expect(ship_address.reload.deleted_at).to be_nil
            expect(bill_address.reload.deleted_at).to be_nil
          end
        end

        context 'when a gift card is applied' do
          let(:gift_card) { Spree::GiftCard.create!(amount: 50, store: cart.store) }

          before do
            Spree::Config[:geocode_addresses] = false
            cart.reload.recalculate_totals!
            Spree::GiftCards::Apply.call(gift_card: gift_card, order: cart)
          end

          after do
            Spree::Config[:geocode_addresses] = true
          end

          it 'releases the gift card balance before destroying the cart' do
            expect(gift_card.reload.amount_used).to be_positive

            subject

            expect(gift_card.reload.amount_remaining).to eq(50)
            expect(gift_card.amount_used).to eq(0)
          end
        end
      end

      context 'when completion has claimed the cart' do
        let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(completing_at: Time.current) } }

        it 'refuses direct service deletion without changing the cart or its items' do
          cart
          expect { subject }.not_to change(Spree::Cart, :count)
          expect(subject).not_to be_success
          expect(cart.reload.line_items).not_to be_empty
          expect(cart.completion_claimed?).to be(true)
        end

        it 'allows deletion after the claim expires' do
          cart.update_column(:completing_at, 1.hour.ago)

          expect(subject).to be_success
          expect(cart).to be_destroyed
        end
      end

      context 'when it cannot be destroyed' do
        context 'because the cart is completed' do
          let(:cart) { spree_carts(:filled).tap { |record| record.update_columns(completed_at: Time.current) } }

          it 'returns failure' do
            expect(subject.success?).to be false
            expect(subject.error.value).to eq I18n.t('spree.cannot_be_destroyed')
          end
        end

        context 'because a payment is completed' do
          let(:cart) { spree_carts(:filled) }
          let!(:payment) do
            Spree::Payment.create!(
              payment_method: spree_payment_methods(:credit_card),
              source: spree_credit_cards(:ready_to_ship),
              response_code: 'BGS-2',
              cart: cart,
              order: nil,
              status: 'completed',
              amount: cart.total
            )
          end

          it 'returns failure' do
            expect(subject.success?).to be false
            expect(subject.error.value).to eq I18n.t('spree.cannot_be_destroyed')
          end
        end
      end
    end

    context 'when nil is given' do
      let(:cart) { nil }

      before { subject }

      it 'returns failure' do
        expect(subject.success?).to be false
        expect(subject.error.value).to eq I18n.t('spree.cannot_be_destroyed')
      end
    end
  end
end
