require 'spec_helper'

RSpec.describe Spree::CSV::OrderLineItemPresenter do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:line_item) { order.line_items.first }
  let(:index) { 0 }
  let(:custom_fields) { [] }
  let(:presenter) { described_class.new(order, line_item, index, custom_fields) }

  describe '#call' do
    subject { presenter.call }

    def money(amount)
      Spree::Money::Rounding.format(amount, order.currency)
    end

    it 'returns array with correct values' do
      expect(subject[0]).to eq order.number
      expect(subject[1]).to eq order.email
      expect(subject[2]).to eq order.status
      expect(subject[3]).to eq order.currency
      expect(subject[4]).to eq money(order.item_total)
      expect(subject[5]).to eq money(order.delivery_total)
      expect(subject[6]).to eq money(order.tax_total)
      expect(subject[7]).to eq order.included_tax_total.positive?
      expect(subject[8]).to eq(order.discount_total.negative? || line_item.promo_total.negative?)
      expect(subject[9]).to eq order.has_free_shipping?
      expect(subject[10]).to eq money(order.discount_total.abs)
      expect(subject[11]).to eq order.promo_code
      expect(subject[12]).to eq money(order.payments.store_credits.sum(:amount).abs)
      expect(subject[13]).to eq money(order.total)
      expect(subject[17]).to eq line_item.product_id
      expect(subject[18]).to eq line_item.quantity
      expect(subject[19]).to eq line_item.sku
      expect(subject[20]).to eq line_item.name
      expect(subject[21]).to eq line_item.price
      expect(subject[22]).to eq line_item.promo_total.abs
      expect(subject[23]).to eq line_item.total
    end

    it 'exports the state code of the billing and shipping addresses' do
      expect(order.bill_address.state_code).to be_present
      expect(order.ship_address.state_code).to be_present

      expect(subject[described_class::HEADERS.index('Billing State')]).to eq order.bill_address.state_code
      expect(subject[described_class::HEADERS.index('Shipping State')]).to eq order.ship_address.state_code
    end

    context 'when index is not zero' do
      let(:index) { 1 }

      it 'returns nil for order-level fields' do
        expect(subject[1]).to be_nil # email
        expect(subject[2]).to be_nil # state
        expect(subject[3]).to be_nil # currency
        expect(subject[4]).to be_nil # item_total
      end

      it 'returns line item specific fields' do
        expect(subject[17]).to eq line_item.product_id
        expect(subject[18]).to eq line_item.quantity
        expect(subject[19]).to eq line_item.sku
      end
    end
  end

  describe '#taxon_dict' do
    let(:category) { Spree::Category.new(name: 'Category 1', pretty_name: 'Category -> Subcategory -> Product') }

    it 'splits category pretty name into array' do
      expect(presenter.send(:taxon_dict, category)).to eq(['Category', 'Subcategory', 'Product'])
    end

    it 'returns empty array for nil category' do
      expect(presenter.send(:taxon_dict, nil)).to eq([])
    end
  end

  describe '#format_date' do
    let(:date) { Time.current }

    it 'formats date according to store timezone' do
      expect(presenter.send(:format_date, date)).to eq(
        date.in_time_zone(order.store.preferred_timezone).strftime('%Y-%m-%d %H:%M:%S')
      )
    end

    it 'returns nil for blank date' do
      expect(presenter.send(:format_date, nil)).to be_nil
    end
  end

  describe 'custom_fields' do
    context 'when index is zero' do
      let(:custom_fields) { ['loyalty_tier', '100'] }
      let(:presenter) { described_class.new(order, line_item, 0, custom_fields) }

      it 'includes custom_fields at the end of the array' do
        result = presenter.call
        expect(result[-2]).to eq 'loyalty_tier'
        expect(result[-1]).to eq '100'
      end
    end

    context 'when index is not zero' do
      let(:custom_fields) { ['loyalty_tier', '100'] }
      let(:presenter) { described_class.new(order, line_item, 1, custom_fields) }

      it 'does not include custom_fields' do
        result = presenter.call
        expect(result).not_to include('loyalty_tier')
        expect(result).not_to include('100')
      end
    end
  end
end
