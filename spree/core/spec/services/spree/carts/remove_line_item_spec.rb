require 'spec_helper'

module Spree
  describe Carts::RemoveLineItem do
    use_record_fixtures

    subject { described_class }

    let(:cart) { spree_carts(:empty) }
    let!(:line_item) { Spree::LineItem.create!(cart: cart, order: nil, variant: variant, price: nil, quantity: 10) }
    let(:variant) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }
    let(:execute) { subject.call cart: cart, line_item: line_item }
    let(:value) { execute.value }

    def cart_with_two_lines
      spree_carts(:filled).tap do |cart|
        cart.line_items.create!(variant: spree_variants(:shirt), quantity: 1, price: 10)
        cart.line_items.reset
      end
    end

    before do
      allow(Spree::Deprecation).to receive(:warn)
      cart.recalculate_totals!
    end

    it 'warns that it is deprecated' do
      execute
      expect(Spree::Deprecation).to have_received(:warn).with(/Spree::Carts::RemoveLineItem is deprecated/)
    end

    context 'remove line item' do
      context 'with any quantity' do
        it 'removes the whole line item' do
          expect(cart.reload.item_total).to eq 200
          expect { execute }.to change { cart.line_items.count }.by(-1)
          expect(execute).to be_success
          expect(value).to eq line_item
          expect(cart.reload.item_total).to eq 0
        end
      end

      context 'with many unique items' do
        let(:cart) { cart_with_two_lines }
        let!(:line_item) { cart.line_items.first }

        it 'removes only the given line item' do
          expect(cart.reload.item_total).to eq 20
          expect(cart.line_items.count).to eq 2
          expect { execute }.to change { cart.line_items.count }.by(-1)
          expect(execute).to be_success
          expect(value).to eq line_item
          expect(cart.reload.item_total).to eq 10
        end
      end
    end

    context 'not given a fulfillment' do
      it 'ensures updated fulfillments' do
        expect(cart).to receive(:ensure_updated_fulfillments)
        expect(execute).to be_success
      end
    end

    context 'stock reservations' do
      let(:cart) { cart_with_two_lines }
      let!(:line_item) { cart.line_items.first }
      let(:other_line_item) { cart.line_items.last }

      before do
        cart.line_items.each do |cart_line_item|
          cart_line_item.variant.stock_levels.first.update!(backorderable: false)
          cart_line_item.variant.stock_levels.first.set_count_on_hand(10)
        end
      end

      context 'when the cart is mid-checkout' do
        before { cart.update_columns(email: 'buyer@example.com') }

        it 'reservation for the removed line item is destroyed via dependent: :destroy' do
          Spree::StockReservation.create!(
            stock_level: line_item.variant.stock_levels.first,
            line_item: line_item,
            cart: cart,
            quantity: line_item.quantity,
            expires_at: 5.minutes.from_now
          )

          expect { subject.call(cart: cart, line_item: line_item) }
            .to change { Spree::StockReservation.where(cart_id: cart.id, line_item_id: line_item.id).count }
            .from(1).to(0)
        end

        it 'remaining line items get a fresh reservation pass' do
          Spree::StockReservation.create!(
            stock_level: other_line_item.variant.stock_levels.first,
            line_item: other_line_item,
            cart: cart,
            quantity: other_line_item.quantity,
            expires_at: 1.minute.from_now
          )
          original_expiry = Spree::StockReservation.find_by(line_item_id: other_line_item.id).expires_at

          travel_to(2.minutes.from_now) do
            subject.call(cart: cart, line_item: line_item)
          end

          new_expiry = Spree::StockReservation.find_by(line_item_id: other_line_item.id).expires_at
          expect(new_expiry).to be > original_expiry
        end

        it 'leaves no orphaned reservations after removing every line item' do
          # Removing the second-to-last item still triggers a Reserve pass over
          # the remaining one. Removing the last item must not leave any
          # reservation rows behind for this cart.
          subject.call(cart: cart, line_item: line_item)
          subject.call(cart: cart, line_item: other_line_item.reload)

          expect(Spree::StockReservation.where(cart_id: cart.id)).to be_empty
        end

        # Re-holding the cart fails on the other line, which has run out, but
        # a removal only gives stock back: it goes through, and the short line
        # is left for the out-of-stock sweep and completion to catch.
        it 'removes the line and releases its hold when another line cannot be re-held' do
          other_line_item.update_column(:quantity, 5)
          other_line_item.variant.stock_levels.first.set_count_on_hand(2)
          level = line_item.variant.stock_levels.first

          result = subject.call(cart: cart, line_item: line_item)

          expect(result).to be_success
          expect(cart.reload.line_items).to eq([other_line_item])
          expect(Spree::StockReservation.where(line_item_id: line_item.id)).to be_empty
          expect(level.reload.reserved_count).to eq(0)
        end
      end

      context 'when the cart is not yet in checkout' do
        it 'does not run a reservation pass' do
          expect {
            subject.call(cart: cart, line_item: line_item)
          }.not_to change { Spree::StockReservation.count }
        end
      end
    end
  end
end
