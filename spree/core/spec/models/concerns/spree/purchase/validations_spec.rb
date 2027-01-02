require 'spec_helper'

RSpec.shared_examples 'a purchase validations host' do
  describe 'money columns' do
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
end

RSpec.describe Spree::Purchase::Validations do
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
