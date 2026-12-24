require 'spec_helper'

RSpec.describe Spree::SellerPayout, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }

  let(:new_record) { Spree::SellerPayout.new(seller: spree_sellers(:northwind), amount: 20, currency: 'USD', provider: 'Spree::PayoutProvider::System') }

  it_behaves_like 'metadata'

  describe 'the transfers it settles' do
    let(:payout) do
      Spree::SellerPayout.create!(
        currency: 'USD',
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        amount: 60
      )
    end

    before do
      spree_orders(:placed, :other_placed).each do |order|
        order.update!(seller: seller)
        Spree::SellerTransfer.create!(
          seller: seller, currency: 'USD', amount: 30, status: 'completed', kind: 'earning',
          provider: 'Spree::PayoutProvider::System', payout: payout, order: order
        )
      end
    end

    it 'names exactly what it paid for' do
      expect(payout.transfers.count).to eq(2)
      expect(payout.transfers_total).to eq(60)
    end

    # A deleted settlement must not erase what the seller earned — the
    # transfers go back to being unsettled and the next sweep picks them up.
    it 'releases its transfers rather than destroying them when it goes' do
      payout.destroy!

      expect(Spree::SellerTransfer.count).to eq(2)
      expect(Spree::SellerTransfer.unsettled.count).to eq(2)
    end
  end

  describe '.owed' do
    it 'is money promised but not yet gone' do
      pending_payout = Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: seller
      )
      processing = Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        status: 'processing'
      )
      Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller
      )

      expect(described_class.owed).to contain_exactly(pending_payout, processing)
    end

    # It may already have been sent. Counting it as still to send is how the
    # same money goes out twice.
    it 'leaves out one whose outcome nobody knows' do
      Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        status: 'unresolved'
      )

      expect(described_class.owed).to be_empty
    end
  end

  # The opposite of #fail! in the one way that matters: the earnings stay
  # claimed, so no later sweep can assemble them into a second settlement.
  describe '#unresolve!' do
    let(:payout) do
      Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: seller
      )
    end

    it 'keeps the earnings it claimed' do
      transfer = Spree::SellerTransfer.create!(
        currency: 'USD',
        amount: 20,
        kind: 'earning',
        provider: 'Spree::PayoutProvider::System',
        status: 'completed',
        seller: seller,
        payout: payout,
        order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
      )

      payout.unresolve!

      expect(transfer.reload.payout_id).to eq(payout.id)
    end

    it 'records that the outcome is unknown' do
      payout.unresolve!

      expect(payout.reload).to be_unresolved
    end
  end
end
