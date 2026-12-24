require 'spec_helper'

RSpec.describe 'seller onboarding lifecycle' do
  use_record_fixtures

  let(:store) { @default_store }

  describe Spree::Sellers::StartOnboarding do
    it 'opens onboarding for an invited seller' do
      seller = Spree::Seller.create!(name: 'Seller 1', store: store, status: 'invited')

      expect(described_class.call(seller: seller)).to be_success
      expect(seller.reload).to be_onboarding
    end

    it 'leaves a seller already onboarding alone rather than erroring' do
      seller = Spree::Seller.create!(name: 'Seller 2', status: 'onboarding', store: store)

      expect(described_class.call(seller: seller)).to be_success
      expect(seller.reload).to be_onboarding
    end

    it 'refuses a seller who is already trading' do
      seller = spree_sellers(:northwind)

      expect(described_class.call(seller: seller)).to be_failure
    end
  end

  describe Spree::Sellers::ReopenOnboarding do
    it 'sends a seller awaiting review back with a note' do
      seller = Spree::Seller.create!(name: 'Seller 3', store: store, status: 'ready_for_review')

      result = described_class.call(seller: seller, note: 'Returns address is a PO box')

      expect(result).to be_success
      expect(seller.reload).to be_onboarding
      expect(seller.metadata['onboarding_reopened_note']).to eq('Returns address is a PO box')
    end

    it 'refuses a seller who is not awaiting review' do
      seller = spree_sellers(:northwind)

      expect(described_class.call(seller: seller)).to be_failure
    end
  end

  describe 'accepting an invitation to a seller' do
    it 'opens onboarding' do
      seller = Spree::Seller.create!(name: 'Seller 4', store: store, status: 'invited')
      invitation = Spree::Invitation.create!(
        email: 'invitee1@example.com',
        inviter: spree_admin_users(:admin),
        resource: seller,
        role: seller.default_user_role
      )

      Spree::SellerOnboardingSubscriber.new.send(
        :start_seller_onboarding,
        instance_double(Spree::Event, payload: { 'id' => invitation.prefixed_id })
      )

      expect(seller.reload).to be_onboarding
    end

    it 'opens onboarding through the configured start onboarding workflow' do
      seller = Spree::Seller.create!(name: 'Seller 5', store: store, status: 'invited')
      invitation = Spree::Invitation.create!(
        email: 'invitee2@example.com',
        inviter: spree_admin_users(:admin),
        resource: seller,
        role: seller.default_user_role
      )
      custom_workflow = class_double(Spree::Sellers::StartOnboarding)
      allow(Spree).to receive(:seller_start_onboarding_workflow).and_return(custom_workflow)
      expect(custom_workflow).to receive(:call).with(seller: seller)

      Spree::SellerOnboardingSubscriber.new.send(
        :start_seller_onboarding,
        instance_double(Spree::Event, payload: { 'id' => invitation.prefixed_id })
      )
    end

    # Through the real event bus, with the subscribers the engine registers:
    # calling the handler directly proves the handler, not that anything ever
    # calls it. This is the difference between the flow working in a spec and
    # working in a running marketplace.
    it 'opens onboarding through the event the acceptance publishes', events: true do
      seller = Spree::Seller.create!(name: 'Seller 6', store: store, status: 'invited')
      invitee = Spree.admin_user_class.create!(email: 'invitee@example.com', password: 'secret123')
      invitation = Spree::Invitation.create!(
        inviter: spree_admin_users(:admin),
        resource: seller,
        email: invitee.email,
        role: seller.default_user_role
      )

      invitation.update!(invitee: invitee)
      expect(Spree.invitation_accept_workflow.call(invitation: invitation)).to be_success

      expect(seller.reload).to be_onboarding
    end
  end
end
