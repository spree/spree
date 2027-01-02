require 'spec_helper'

RSpec.shared_examples 'a gift cards host' do
  describe '#gift_card_total / #total_minus_gift_cards' do
    let(:gift_card) { Spree::GiftCard.create!(amount: record.total) }

    before { record.apply_gift_card(gift_card) }

    it 'returns the applied gift card total' do
      expect(record.gift_card_total).to eq(gift_card.amount)
      expect(record.total_minus_gift_cards).to eq(record.total - gift_card.amount)
    end

    # A gift card is redeemed as store credit; reporting it in both totals
    # would have a summary deduct it twice.
    it 'is left out of the store credit total' do
      expect(record.total_applied_store_credit).to eq(gift_card.amount)
      expect(record.store_credit_total).to eq(0)
    end
  end

  describe '#apply_gift_card' do
    let(:gift_card) { Spree::GiftCard.create!(amount: record.total) }

    it 'applies the gift card to the record' do
      expect { record.apply_gift_card(gift_card) }.to change(record, :gift_card).from(nil).to(gift_card)
    end
  end

  describe '#remove_gift_card' do
    let(:gift_card) { Spree::GiftCard.create!(amount: 10) }

    it 'removes the gift card from the record' do
      record.update!(gift_card: gift_card)

      expect { record.remove_gift_card }.to change(record, :gift_card).from(gift_card).to(nil)
    end
  end

  describe '#redeem_gift_card' do
    it 'is a no-op without a gift card' do
      expect(record.redeem_gift_card).to be_nil
    end
  end
end

RSpec.describe Spree::Purchase::GiftCards do
  use_record_fixtures

  let(:store) { @default_store }

  context 'included in Spree::Cart' do
    let(:record) { spree_carts(:filled).tap { |cart| cart.update!(customer: spree_customers(:jane)) } }

    it_behaves_like 'a gift cards host'
  end

  context 'included in Spree::Order' do
    let(:record) { spree_orders(:draft) }

    it_behaves_like 'a gift cards host'
  end
end
