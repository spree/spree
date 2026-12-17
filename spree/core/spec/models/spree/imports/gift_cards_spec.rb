require 'spec_helper'

RSpec.describe Spree::Imports::GiftCards, type: :model do
  let(:store) { @default_store }
  let(:import) { create(:gift_cards_import, store: store) }

  it 'can be reverted' do
    expect(described_class).to be_revertable
  end

  it 'requires the gift_cards scope, the same permission as issuing a card by hand' do
    expect(described_class.required_scope).to eq(:gift_cards)
  end

  describe '#revert_item' do
    it 'deletes a card the import created, even one partly spent on the old platform' do
      gift_card = create(:gift_card, store: store, import: import, amount: 50, amount_used: 20, status: 'partially_redeemed')

      expect(import.revert_item(gift_card)).to eq(:reverted)
      expect(Spree::GiftCard.exists?(gift_card.id)).to be(false)
    end

    it 'deletes the card with its external reference' do
      gift_card = create(:gift_card, store: store, import: import)
      gift_card.set_external_id('shopify', '7012345')

      expect { import.revert_item(gift_card) }.to change(Spree::ExternalReference, :count).by(-1)
    end

    it 'keeps a card that was used in this store since' do
      gift_card = create(:gift_card, store: store, import: import, amount: 50)
      create(:store_credit, originator: gift_card, amount: 5)

      expect(import.revert_item(gift_card)).to eq(:used)
      expect(gift_card.reload.amount).to eq(50)
    end

    it 'keeps a card the import matched but did not create' do
      gift_card = create(:gift_card, store: store, import: create(:gift_cards_import, store: store))

      expect(import.revert_item(gift_card)).to eq(:not_created)
      expect(Spree::GiftCard.exists?(gift_card.id)).to be(true)
    end
  end
end
