require 'spec_helper'

module Spree
  describe Orders::AddItem do
    use_record_fixtures

    subject { described_class }

    let(:order) { spree_orders(:placed) }
    let(:variant) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }

    describe '#call' do
      it 'adds a line item to the placed order and re-sums its totals' do
        expect do
          result = subject.call(order: order, variant: variant, quantity: 2)

          expect(result).to be_success
          expect(result.value).to have_attributes(variant: variant, quantity: 2)
        end.to change { order.line_items.count }.by(1)

        expect(order.reload.item_total).to eq(10 + 40)
      end

      it 'taxes a new line, because a placed order does not estimate again' do
        Spree::TaxRate.create!(name: 'US', amount: 0.1, tax_category: variant.tax_category, country_code: 'US', store: order.store)
        previous_tax = order.reload.additional_tax_total

        result = subject.call(order: order, variant: variant, quantity: 2)

        expect(result).to be_success
        line = order.line_items.find_by(variant: variant)
        expect(line.tax_lines).to be_present
        expect(line.additional_tax_total).to eq(4)
        expect(order.reload.additional_tax_total).to eq(previous_tax + 4)
      end

      it 'increments an existing line item instead of adding a new one' do
        subject.call(order: order, variant: variant, quantity: 1)

        expect do
          result = subject.call(order: order, variant: variant, quantity: 2)

          expect(result).to be_success
        end.not_to change { order.line_items.count }

        expect(order.line_items.find_by(variant: variant).quantity).to eq(3)
      end

      # Credits point at the sale rows, so a quantity change must not replace them.
      it 'keeps the sale tax rows of an existing line when its quantity changes' do
        Spree::TaxRate.create!(name: 'US', amount: 0.1, tax_category: variant.tax_category, country_code: 'US', store: order.store)
        subject.call(order: order, variant: variant, quantity: 1)
        line = order.line_items.find_by(variant: variant)
        sale_rows = line.tax_lines.reload.map { |row| [row.id, row.amount] }

        result = subject.call(order: order, variant: variant, quantity: 2)

        expect(result).to be_success
        expect(line.reload.quantity).to eq(3)
        expect(line.tax_lines.map { |row| [row.id, row.amount] }).to eq(sale_rows)
      end

      it 'fails when the variant has insufficient stock' do
        variant.stock_levels.first.update!(backorderable: false)

        result = subject.call(order: order, variant: variant, quantity: 10)

        expect(result).to be_failure
        expect(order.reload.line_items.map(&:variant)).not_to include(variant)
      end

      it 'does not run a stock reservation pass on a placed order' do
        expect do
          subject.call(order: order, variant: variant, quantity: 1)
        end.not_to change { Spree::StockReservation.count }
      end

      context 'when the order has been paid in full' do
        before do
          create_payment(response_code: 'BGS-1', amount: order.total, order: order, status: 'completed')
          order.update_statuses!
        end

        it 'reads partially paid once the new item raises the total' do
          expect do
            subject.call(order: order, variant: variant, quantity: 1)
          end.to change { order.reload.payment_status }.from('paid').to('partially_paid')
        end
      end
    end
  end
end
