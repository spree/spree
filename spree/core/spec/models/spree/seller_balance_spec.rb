require 'spec_helper'

RSpec.describe Spree::SellerBalance, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }

  def earn(amount, currency: 'USD', status: 'completed')
    Spree::SellerTransfer.create!(
      seller: seller, currency: currency, amount: amount, status: status, kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      order: Spree::Order.create!(store: store, seller: seller, currency: currency, email: 'buyer@example.com')
    )
  end

  describe '.for' do
    it 'reads earned, paid, pending and the balance off the ledger' do
      earn(40)
      earn(30)
      earn(-5)
      earn(25, status: 'pending')
      earn(10, status: 'unresolved')
      earn(7, status: 'failed')
      settled = Spree::SellerPayout.create!(
        currency: 'USD',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 50
      )
      earn(50).update!(payout: settled)
      Spree::SellerPayout.create!(currency: 'USD', provider: 'Spree::PayoutProvider::System', seller: seller, amount: 15)

      balance = described_class.for(seller, 'USD')

      expect(balance.earned).to eq(115)
      expect(balance.paid).to eq(50)
      expect(balance.balance).to eq(65)
      expect(balance.pending).to eq(35)
      expect(balance.display_balance.to_s).to eq('$65.00')
    end

    it 'answers what Seller#balance answers' do
      earn(40)
      settled = Spree::SellerPayout.create!(
        currency: 'USD',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        amount: 10
      )
      earn(10).update!(payout: settled)

      expect(described_class.for(seller, 'USD').balance).to eq(seller.balance('USD'))
    end

    # Two sale currencies can settle into one account currency. That is two
    # positions and one deposit — the figures reconcile, but neither row is
    # the payout on its own.
    it 'reconciles with the payout when two sale currencies settle into one' do
      earn(100)
      earn(50, currency: 'EUR')
      Spree::SellerTransfer.where(currency: 'USD').update_all(settled_amount: 75, settled_currency: 'GBP')
      Spree::SellerTransfer.where(currency: 'EUR').update_all(settled_amount: 42, settled_currency: 'GBP')

      payable = seller.balances.select { |balance| balance.settlement_currency == 'GBP' }

      expect(payable.map(&:balance)).to contain_exactly(75, 42)
      expect(payable.sum(&:balance)).to eq(seller.balance('GBP'))
      expect(seller.balance('GBP')).to eq(117)
    end

    it 'keeps another currency out' do
      earn(40)
      earn(30, currency: 'EUR')

      expect(described_class.for(seller, 'EUR').earned).to eq(30)
    end
  end
end
