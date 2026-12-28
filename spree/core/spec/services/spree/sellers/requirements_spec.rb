require 'spec_helper'

RSpec.describe Spree::Sellers::Requirements do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:newcomer) }

  subject(:requirements) { described_class.new(seller.reload) }

  before { store.seller_requirements.destroy_all }

  describe '#statuses' do
    it 'is empty when the marketplace asks for nothing' do
      expect(requirements.statuses).to be_empty
      expect(requirements).to be_met
    end

    it 'follows the operator’s order' do
      second = Spree::SellerRequirements::BillingAddress.create!(store: store)
      first = Spree::SellerRequirements::AcceptTerms.create!(store: store)
      first.move_to_top

      expect(requirements.statuses.map(&:kind)).to eq(%w[accept_terms billing_address])
      expect(second.reload.position).to be > first.reload.position
    end

    it 'leaves out requirements the operator switched off' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store, active: false)

      expect(requirements.statuses).to be_empty
    end

    it 'carries the submission behind a status' do
      requirement = Spree::SellerRequirements::OperatorReview.create!(name: 'Manual check 1', store: store)
      submission = Spree::SellerRequirementSubmission.create!(seller: seller, requirement: requirement)

      expect(requirements.statuses.first.submission).to eq(submission)
    end
  end

  describe '#blocking' do
    it 'holds only the required ones that are unmet' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store, required: true)
      Spree::SellerRequirements::BillingAddress.create!(store: store, required: false)

      expect(requirements.blocking.map(&:kind)).to eq(['accept_terms'])
      expect(requirements).not_to be_met
    end

    it 'is empty once every required one is met' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store)
      seller.update!(terms_accepted_at: Time.current)

      expect(described_class.new(seller.reload).blocking).to be_empty
    end
  end

  describe '#progress' do
    it 'counts optional requirements too, so it does not jump' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store, required: true)
      Spree::SellerRequirements::BillingAddress.create!(store: store, required: false)
      seller.update!(terms_accepted_at: Time.current)

      expect(described_class.new(seller.reload).progress).to eq(done: 1, total: 2)
    end

    it 'reads as finished when nothing is asked' do
      expect(requirements.progress).to eq(done: 0, total: 0)
    end
  end
end
