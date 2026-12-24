require 'spec_helper'

RSpec.shared_examples 'a purchase validations host' do
  describe 'money columns' do
    it 'rejects a negative positive-only total' do
      record = new_record(item_total: -1)

      expect(record).not_to be_valid
      expect(record.errors[:item_total]).to be_present
    end

    it 'rejects a positive discount_total' do
      record = new_record(discount_total: 3)

      expect(record).not_to be_valid
      expect(record.errors[:discount_total]).to be_present
    end

    it 'rejects totals beyond the money threshold' do
      record = new_record(total: Spree::Purchase::Validations::MONEY_THRESHOLD)

      expect(record).not_to be_valid
      expect(record.errors[:total]).to be_present
    end

    # Only the money columns are read: whether the store sells in the
    # currency is a separate check.
    def money_errors(**attributes)
      record = new_record(**attributes)
      record.valid?
      record.errors.to_hash.slice(*Spree::Purchase::Validations::MONEY_COLUMNS)
    end

    it 'accepts a dong total above one hundred million' do
      expect(money_errors(currency: 'VND', item_total: 300_000_000, total: 300_000_000)).to be_empty
    end

    it 'accepts a dinar total to the thousandth' do
      errors = money_errors(currency: 'KWD', item_total: BigDecimal('2.125'), delivery_total: 6, total: BigDecimal('8.125'))

      expect(errors).to be_empty
    end

    it 'rejects a total with more decimals than its currency' do
      errors = money_errors(currency: 'USD', item_total: BigDecimal('2.125'), total: BigDecimal('2.125'))

      expect(errors.keys).to contain_exactly(:item_total, :total)
    end

    it 'accepts digits past the column scale, which are never stored' do
      expect(money_errors(currency: 'USD', payment_total: BigDecimal('19.990000000000002'), total: '2.00001')).to be_empty
    end

    it 'accepts a yen total holding the two decimals older orders carry' do
      expect(money_errors(currency: 'JPY', item_total: BigDecimal('123.4'), total: BigDecimal('123.4'))).to be_empty
    end
  end

  describe 'total_quantity' do
    it 'rejects negative and fractional quantities' do
      expect(new_record(total_quantity: -1)).not_to be_valid
      expect(new_record(total_quantity: 1.5)).not_to be_valid
      expect(new_record(total_quantity: 3)).to be_valid
    end
  end

end

RSpec.describe Spree::Purchase::Validations do
  let(:store) { @default_store }

  context 'included in Spree::Cart' do
    def new_record(**attributes)
      Spree::Cart.new(store: @default_store, currency: 'USD', **attributes)
    end

    it_behaves_like 'a purchase validations host'
  end

  context 'included in Spree::Order' do
    def new_record(**attributes)
      Spree::Order.new(store: @default_store, currency: 'USD', email: 'buyer@example.com', **attributes)
    end

    it_behaves_like 'a purchase validations host'
  end
end
