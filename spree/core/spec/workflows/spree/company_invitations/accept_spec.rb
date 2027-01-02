require 'spec_helper'

describe Spree::CompanyInvitations::Accept do
  use_record_fixtures

  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@example.com') }
  let(:invited_customer) { create_customer(email: 'new@example.com') }

  context 'with a registration payload' do
    it 'creates the customer through the registration workflow and lands as a membership' do
      result = described_class.call(
        invitation: invitation,
        customer_attributes: { password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret',
                               first_name: 'Ada' }
      )

      expect(result).to be_success
      membership = result.value
      expect(membership.company).to eq(company)
      # The account is created with the invited email, never a client-supplied one.
      expect(membership.customer.email).to eq('new@example.com')
      expect(invitation.reload).to be_accepted
      expect(invitation.customer).to eq(membership.customer)
      # The emailed token proves they read mail there.
      expect(membership.customer.reload).to be_email_confirmed
    end

    it 'tells someone who already has an account to sign in' do
      invited_customer

      result = described_class.call(
        invitation: invitation,
        customer_attributes: { password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret' }
      )

      expect(result).to be_failure
      expect(invitation.errors[:email].sole).to include('Sign in')
      expect(invitation.reload).to be_pending
    end

    it 'leaves no account behind when joining is refused after registering' do
      key = 'company_invitations.accept.after_accept'
      handler = ->(workflow) { workflow.reject!('Seat limit reached') }
      Spree.hooks.register(key, handler)

      result = described_class.call(
        invitation: invitation,
        customer_attributes: { password: 'Sup3r-secret', terms_of_service: true }
      )

      expect(result).to be_failure
      expect(store.customers.lookup_by_email('new@example.com')).to be_nil
      expect(Spree::ConsentRecord.where(email: 'new@example.com')).to be_empty
      expect(company.memberships).to be_empty
      expect(invitation.reload).to be_pending
    ensure
      Spree.hooks.unregister(key, handler)
    end

    it 'subscribes a customer who opted in even when a hook saves them again' do
      key = 'customers.create.after_create'
      handler = ->(workflow) { workflow.customer.update!(last_name: 'Lovelace') }
      Spree.hooks.register(key, handler)

      result = described_class.call(
        invitation: invitation,
        customer_attributes: { password: 'Sup3r-secret', accepts_email_marketing: true }
      )

      subscriber = Spree::NewsletterSubscriber.find_by!(email: 'new@example.com', store: store)
      expect(subscriber).to be_verified
      expect(subscriber.customer).to eq(result.value.customer)
    ensure
      Spree.hooks.unregister(key, handler)
    end

    it 'fails when registration fails and leaves the invitation pending' do
      result = described_class.call(invitation: invitation, customer_attributes: { password: 'short' })

      expect(result).to be_failure
      expect(invitation.reload).to be_pending
    end
  end

  context 'with an authenticated customer' do
    it 'binds the invitation to the customer it was addressed to' do
      customer = create_customer(email: 'new@example.com')

      result = described_class.call(invitation: invitation, customer: customer)

      expect(result).to be_success
      expect(result.value.customer).to eq(customer)
      expect(invitation.reload.customer).to eq(customer)
      expect(customer.reload).to be_email_confirmed
    end

    it 'matches the email however it was capitalised on signup' do
      customer = create_customer(email: 'New@Example.com')

      expect(described_class.call(invitation: invitation, customer: customer)).to be_success
    end

    # The token names one person. Spending it from another signed-in account
    # would hand that account standing over the company — buying, reading the
    # subtree's orders, revoking the other members' invitations.
    it 'refuses a customer the invitation was not addressed to' do
      result = described_class.call(invitation: invitation, customer: spree_customers(:jane))

      expect(result).to be_failure
      expect(invitation.reload).to be_pending
      expect(company.memberships.reload).to be_empty
      expect(spree_customers(:jane).reload).not_to be_email_confirmed
    end

    # Joined another way after the invitation went out.
    it 'is idempotent for an existing member, who keeps their role' do
      invitation.update!(role: company.admin_role)
      customer = create_customer(email: 'new@example.com')
      membership = Spree::CompanyMembership.create!(company: company, customer: customer)

      result = described_class.call(invitation: invitation, customer: customer)

      expect(result).to be_success
      expect(result.value).to eq(membership)
      expect(membership.reload.role).to eq(company.buyer_role)
      expect(invitation.reload).to be_accepted
    end
  end

  context 'when a member sent it' do
    let(:inviter) do
      Spree::CompanyMembership.create!(company: company, customer: spree_customers(:jane), role: company.admin_role).customer
    end
    let(:invitation) do
      Spree::CompanyInvitation.create!(
        company: company,
        email: 'new@example.com',
        inviter: inviter,
        role: company.admin_role
      )
    end

    it 'accepts while the inviter can still give the role' do
      expect(described_class.call(invitation: invitation, customer: invited_customer)).to be_success
    end

    it 'refuses once the inviter is deleted' do
      invitation
      inviter.destroy!

      expect(described_class.call(invitation: invitation.reload, customer: invited_customer)).to be_failure
      expect(invitation.reload).to be_pending
    end

    it 'refuses once the inviter can no longer give the role' do
      invitation
      company.memberships.find_by!(customer: inviter).update!(role: company.buyer_role)

      expect(described_class.call(invitation: invitation, customer: invited_customer)).to be_failure
      expect(invitation.reload).to be_pending
    end
  end

  # Another request gets in after the first check, before the locks are held.
  context 'when something changes before the locks are held' do
    let(:inviter) do
      Spree::CompanyMembership.create!(company: company, customer: spree_customers(:jane), role: company.admin_role).customer
    end
    let(:invitation) do
      Spree::CompanyInvitation.create!(
        company: company,
        email: 'new@example.com',
        inviter: inviter,
        role: company.admin_role
      )
    end
    let(:customer_attributes) { { password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret' } }

    def accept_while(&change)
      allow(Spree::Company).to receive(:lock).and_wrap_original do |lock|
        change.call
        lock.call
      end

      described_class.call(invitation: invitation, customer_attributes: customer_attributes)
    end

    it 'refuses an invitation withdrawn meanwhile' do
      result = accept_while { Spree::CompanyInvitation.find(invitation.id).revoke! }

      expect(result.error.value).to eq(:invitation_not_pending)
      expect(store.customers.lookup_by_email(invitation.email)).to be_nil
      expect(company.memberships.pluck(:customer_id)).to contain_exactly(inviter.id)
      expect(invitation.reload).not_to be_accepted
    end

    it 'refuses one whose sender lost the role meanwhile' do
      result = accept_while { company.memberships.find_by!(customer: inviter).update!(role: company.buyer_role) }

      expect(result).to be_failure
      expect(store.customers.lookup_by_email(invitation.email)).to be_nil
      expect(company.memberships.pluck(:customer_id)).to contain_exactly(inviter.id)
    end
  end

  # The move lands after the root to lock was read.
  it 'refuses when the company moves to another tree before the lock is held' do
    division = Spree::Company.create!(name: 'Division 1', kind: 'division', parent: company)
    other = Spree::Company.create!(name: 'Acme Corp 2', store: store)
    invitation = Spree::CompanyInvitation.create!(company: division, email: 'new@example.com')
    allow(Spree::Company).to receive(:lock).and_wrap_original do |lock|
      Spree::Company.where(id: division.id).update_all(parent_id: other.id)
      lock.call
    end

    result = described_class.call(invitation: invitation, customer: invited_customer)

    expect(result).to be_failure
    expect(division.memberships.reload).to be_empty
    expect(invitation.reload).to be_pending
  end

  it 'refuses an expired invitation' do
    invitation.update!(expires_at: 1.day.ago)

    expect(described_class.call(invitation: invitation, customer: invited_customer)).to be_failure
  end

  it 'refuses a revoked invitation' do
    invitation.revoke!

    expect(described_class.call(invitation: invitation, customer: invited_customer)).to be_failure
  end

  it 'refuses spending the token twice' do
    described_class.call(invitation: invitation, customer: invited_customer)

    expect(described_class.call(invitation: invitation, customer: invited_customer)).to be_failure
  end

  it "gives the member the invitation's role" do
    invitation.update!(role: company.admin_role)

    result = described_class.call(invitation: invitation, customer: invited_customer)

    expect(result.value.role).to eq(company.admin_role)
  end
end
