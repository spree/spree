require 'spec_helper'

module Spree
  describe PurchaseOrder, type: :model do
    use_record_fixtures

    let(:store) { Spree::Store.default }

    let(:new_record) { Spree::PurchaseOrder.new(supplier: Spree::Supplier.create!(name: 'Paper Mill'), destination_location: spree_stock_locations(:warehouse)) }

    it_behaves_like 'metadata'
    it_behaves_like 'lifecycle events'

    let(:supplier) { Supplier.create!(store: store, name: 'Supplier') }

    def new_purchase_order(**attributes)
      described_class.new(
        store: store,
        supplier: supplier,
        destination_location: spree_stock_locations(:warehouse),
        **attributes
      )
    end

    def ten_mugs
      PurchaseOrderItem.new(variant: spree_variants(:large_mug), quantity_ordered: 10, unit_cost: 12.5)
    end

    describe 'defaults' do
      subject(:purchase_order) { new_purchase_order.tap(&:save!) }

      it 'opens as a draft with a PO number' do
        expect(purchase_order).to be_draft
        expect(purchase_order.number).to start_with('PO')
      end

      it 'takes the store currency unless told otherwise' do
        expect(purchase_order.currency).to eq(store.default_currency)
        expect(new_purchase_order(currency: 'EUR').tap(&:save!).currency).to eq('EUR')
      end
    end

    describe 'validations' do
      it 'refuses two lines for the same variant' do
        purchase_order = new_purchase_order(items: [ten_mugs, ten_mugs])

        expect(purchase_order).to be_invalid
        expect(purchase_order.errors[:items]).to include(I18n.t('spree.errors.messages.duplicate_variant'))
      end

      it 'allows an empty draft but not an empty placed order' do
        purchase_order = new_purchase_order

        expect(purchase_order).to be_valid

        purchase_order.status = 'ordered'
        expect(purchase_order).to be_invalid
      end
    end

    describe 'date scopes' do
      let!(:late) { purchase_order_due('ordered', Date.yesterday) }
      let!(:due_today) { purchase_order_due('ordered', Date.current) }
      let!(:undated) { purchase_order_due('ordered', nil) }
      let!(:late_but_received) { purchase_order_due('received', Date.yesterday) }

      def purchase_order_due(status, date)
        new_purchase_order(status: status, expected_at: date, cancel_by: date, items: [ten_mugs]).tap(&:save!)
      end

      %i[overdue past_cancel_by].each do |scope|
        describe ".#{scope}" do
          it 'splits open orders into late and not late, leaving closed ones on neither side' do
            expect(described_class.ransack(scope => true).result).to contain_exactly(late)
            expect(described_class.ransack(scope => 'false').result).to contain_exactly(due_today, undated)
          end

          it 'takes the side as a list, the way a multi-select filter sends it' do
            expect(described_class.ransack(scope => ['true']).result).to contain_exactly(late)
            expect(described_class.ransack(scope => ['false']).result).to contain_exactly(due_today, undated)
          end

          it 'applies no constraint when both sides are asked for' do
            expect(described_class.ransack(scope => %w[true false]).result).
              to contain_exactly(late, due_today, undated, late_but_received)
          end
        end
      end
    end

    describe '#subtotal' do
      it 'is what the supplier will invoice for everything ordered' do
        purchase_order = new_purchase_order.tap(&:save!)
        purchase_order.items.create!(variant: spree_variants(:large_mug), quantity_ordered: 10, unit_cost: 12.5)
        purchase_order.items.create!(variant: spree_variants(:large_hoodie), quantity_ordered: 3, unit_cost: 4)

        expect(purchase_order.subtotal).to eq(137)
        expect(purchase_order.display_subtotal.to_s).to eq('$137.00')
      end
    end

    describe 'items' do
      subject(:item) do
        ten_mugs.tap { |item| item.update!(purchase_order: new_purchase_order, quantity_received: 4) }
      end

      it 'reports what is still owed' do
        expect(item.quantity_expected).to eq(10)
        expect(item.outstanding).to eq(6)
        expect(item).to be_under_received
      end

      # A line shows the variant's own image, and the product's when the
      # variant has none — the fallback an order's line item already uses.
      it 'shows the variant image, or the product image when there is none' do
        product_image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: item.variant.product)

        expect(item.reload.thumbnail).to eq(product_image)

        variant_image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: item.variant)

        expect(item.reload.thumbnail).to eq(variant_image)
      end

      it 'costs the whole line at the agreed unit price' do
        expect(item.total_cost).to eq(125)
        expect(item.display_unit_cost.to_s).to eq('$12.50')
      end

      # Two of forty refused at the dock are still owed by the supplier, but
      # they are not on their way: outstanding keeps them, incoming does not.
      it 'stops expecting units the dock refused' do
        item.assign_attributes(quantity_ordered: 40, quantity_received: 38, quantity_rejected: 2)

        expect(item.outstanding).to eq(2)
        expect(item.incoming).to eq(0)
      end

      # Twelve against ten ordered is what the supplier sent, so the line
      # reports it rather than refusing it.
      it 'reports units above the order as over-received, and owes nothing' do
        item.quantity_received = 12

        expect(item).to be_valid
        expect(item).to have_attributes(quantity_over: 2, outstanding: 0)
        expect(item).to be_over_received
      end
    end
  end
end
