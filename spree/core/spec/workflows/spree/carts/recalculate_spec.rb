require 'spec_helper'

module Spree
  RSpec.describe Carts::Recalculate do
    let(:category) { Spree::TaxCategory.find_by(is_default: true) || create(:tax_category, is_default: true) }
    let!(:rate) { Spree::TaxRate.create!(name: 'US', amount: 0.1, tax_category: category, country_code: 'US') }
    let(:cart) { create(:cart_ready_for_delivery, line_items_count: 1) }
    let(:east) { create(:stock_location, name: 'East', propagate_all_variants: false) }

    # Two more lines stocked only in a second warehouse, so the cart ships
    # from two.
    before do
      2.times do
        variant = create(:variant, price: 10, tax_category: category)
        variant.stock_levels.update_all(count_on_hand: 0)
        east.stock_level_or_create(variant).update_columns(count_on_hand: 10)
        create(:line_item, cart: cart, order: nil, variant: variant, quantity: 1, price: 10, skip_tax_estimation: true)
      end
    end

    # The number of warehouses the cart ships from at each estimate.
    def record_estimates
      [].tap do |warehouses|
        allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate).and_wrap_original do |method, owner, *args, **kwargs|
          warehouses << owner.fulfillments.map(&:stock_location_id).uniq.size
          method.call(owner, *args, **kwargs)
        end
      end
    end

    def charged
      cart.reload.slice(:additional_tax_total, :included_tax_total, :total)
    end

    it 'quotes once, after both warehouses are proposed' do
      warehouses = record_estimates

      expect(described_class.call(cart: cart.reload)).to be_success
      expect(warehouses).to eq([2])
    end

    it 'runs a replacement totals workflow once, after the proposals exist' do
      seen = []
      totals = Class.new(Spree::Carts::RecalculateTotals)
      totals.define_method(:perform) do |cart:|
        seen << cart.fulfillments.map(&:stock_location_id).uniq.size
        super(cart: cart)
      end
      stub_const('MyApp::RecalculateTotals', totals)
      allow(Spree).to receive(:cart_recalculate_totals_workflow).and_return(MyApp::RecalculateTotals)

      expect(described_class.call(cart: cart.reload)).to be_success
      expect(seen).to eq([2])
    end

    shared_examples 'the full recalculation amounts' do |tax_column|
      it 'charges tax on the final pass, and the next pass matches' do
        described_class.call(cart: cart.reload)
        quoted = charged
        cart.recalculate_totals!

        expect(quoted[tax_column]).to be_positive
        expect(charged).to eq(quoted)
      end

      it 'keeps that charge after a quantity change and a removal' do
        lines = cart.line_items.order(:id).to_a
        Carts::UpsertItems.call(cart: cart.reload, items: [{ line_item_id: lines.last.id, quantity: 3 }])
        Carts::UpsertItems.call(cart: cart.reload, items: [{ line_item_id: lines.first.id, quantity: 0 }])
        quoted = charged
        cart.recalculate_totals!

        expect(quoted[tax_column]).to be_positive
        expect(charged).to eq(quoted)
      end
    end

    it_behaves_like 'the full recalculation amounts', 'additional_tax_total'

    context 'with tax-inclusive prices' do
      before { cart.market.update!(tax_inclusive: true) }

      it_behaves_like 'the full recalculation amounts', 'included_tax_total'
    end

    it 'keeps the previous proposals and totals when the tax provider refuses' do
      described_class.call(cart: cart.reload)
      totals = cart.reload.slice(:total, :additional_tax_total, :delivery_total)
      fulfillment_ids = cart.fulfillments.map(&:id)
      cart.line_items.order(:id).first.update_columns(quantity: 2)

      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate).
        and_raise(Spree::Tax::ProviderUnavailable.new('tax down'))

      expect { described_class.call(cart: cart) }.to raise_error(Spree::Tax::ProviderUnavailable)
      expect(cart.fulfillments.map(&:id)).to eq(fulfillment_ids)
      expect(cart.slice(:total, :additional_tax_total, :delivery_total)).to eq(totals)
    end

    it 'keeps the previous proposals and totals when the totals step fails' do
      described_class.call(cart: cart.reload)
      totals = cart.reload.slice(:item_total, :total)
      fulfillment_ids = cart.fulfillments.map(&:id)
      cart.line_items.order(:id).first.update_columns(quantity: 2)
      stub_const('MyApp::RefusingTotals', Class.new(Spree::Carts::RecalculateTotals) do
        def perform(cart:)
          failure(cart, 'refused')
        end
      end)
      allow(Spree).to receive(:cart_recalculate_totals_workflow).and_return(MyApp::RefusingTotals)

      expect(described_class.call(cart: cart)).to be_failure
      expect(cart.fulfillments.map(&:id)).to eq(fulfillment_ids)
      expect(cart.slice(:item_total, :total)).to eq(totals)
    end

    it 'quotes once when a quantity changes, and taxes the new quantity' do
      line = cart.line_items.order(:id).last
      estimates = []
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate).and_wrap_original do |original, owner, items = nil, **inputs|
        estimates << items
        original.call(owner, items, **inputs)
      end

      expect(
        Carts::UpsertItems.call(cart: cart.reload, items: [{ line_item_id: line.id, quantity: 4 }])
      ).to be_success
      expect(estimates).to eq([nil])
      expect(line.reload.quantity).to eq(4)
      expect(line.additional_tax_total).to eq(4)
    end
  end
end
