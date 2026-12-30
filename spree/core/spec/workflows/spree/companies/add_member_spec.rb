require 'spec_helper'

describe Spree::Companies::AddMember do
  use_record_fixtures

  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  context 'when the email matches an existing customer' do
    let!(:customer) { create_customer(email: 'buyer@example.com', email_confirmed_at: Time.current) }

    # Whoever created the account may not own the address staff typed.
    it 'invites instead when the customer has not confirmed it' do
      customer.update!(email_confirmed_at: nil)

      expect(described_class.call(company: company, email: 'buyer@example.com').value).to be_a(Spree::CompanyInvitation)
      expect(company.memberships).to be_empty
    end

    it 'creates the membership immediately' do
      result = described_class.call(company: company, email: 'Buyer@Example.com')

      expect(result).to be_success
      expect(result.value).to be_a(Spree::CompanyMembership)
      expect(result.value.customer).to eq(customer)
    end

    # The token proves the invitee owns the address; a member typing an email
    # cannot vouch for that.
    it 'invites instead when acceptance is required' do
      result = described_class.call(company: company, email: 'buyer@example.com', require_acceptance: true)

      expect(result.value).to be_a(Spree::CompanyInvitation)
      expect(company.memberships).to be_empty
    end

    it 'refuses a duplicate membership' do
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(described_class.call(company: company, email: 'buyer@example.com')).to be_failure
    end
  end

  context 'when given a customer' do
    let(:customer) { spree_customers(:jane) }

    it 'creates the membership immediately, without an email' do
      result = described_class.call(company: company, customer: customer)

      expect(result).to be_success
      expect(result.value).to be_a(Spree::CompanyMembership)
      expect(result.value.customer).to eq(customer)
    end

    it 'invites them instead when acceptance is required' do
      result = described_class.call(company: company, customer: customer, require_acceptance: true)

      expect(result.value).to be_a(Spree::CompanyInvitation)
      expect(result.value.email).to eq(customer.email)
      expect(company.memberships).to be_empty
    end
  end

  context 'when the email is unknown' do
    it 'creates an invitation instead' do
      result = described_class.call(company: company, email: 'new@example.com')

      expect(result).to be_success
      expect(result.value).to be_a(Spree::CompanyInvitation)
      expect(result.value.email).to eq('new@example.com')
      expect(result.value.inviter).to be_nil
    end

    it 'records the inviting member' do
      inviter = spree_customers(:jane)

      result = described_class.call(company: company, email: 'new@example.com', inviter: inviter)

      expect(result.value.inviter).to eq(inviter)
    end

    # A store must not send mail to strangers for an unconfirmed sign-up.
    it 'refuses an inviter who registered the company and has not confirmed their email' do
      stub_store_preferences(require_customer_email_confirmation: true)
      inviter = create_customer(email: 'founder@example.com')
      company.update!(registered_by: inviter)
      Spree::CompanyMembership.create!(company: company, customer: inviter, role: company.admin_role)
      division = Spree::Company.create!(name: 'Division 1', kind: 'division', parent: company, store: store)

      [company, division].each do |node|
        result = described_class.call(company: node, email: 'new@example.com', inviter: inviter, require_acceptance: true)
        expect(result.error.value).to eq(:email_confirmation_required)
      end
      expect(Spree::CompanyInvitation.count).to eq(0)

      inviter.update!(email_confirmed_at: Time.current)
      expect(described_class.call(company: Spree::Company.find(company.id), email: 'new@example.com', inviter: inviter)).to be_success
    end

    it 'refuses a duplicate pending invitation' do
      Spree::CompanyInvitation.create!(company: company, email: 'new@example.com')

      expect(described_class.call(company: company, email: 'new@example.com')).to be_failure
    end
  end

  describe 'role' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 2') }

    it 'gives a known customer the role asked for' do
      customer = create_customer(email: 'customer2@example.com', store: company.store)
      result = described_class.call(company: company, customer: customer, role: company.admin_role)

      expect(result.value.role).to eq(company.admin_role)
    end

    it 'carries the role on the invitation, and Buyer without one' do
      invited = described_class.call(company: company, email: 'new@example.com', role: company.admin_role).value
      defaulted = described_class.call(company: company, email: 'other@example.com').value

      expect(invited.role).to eq(company.admin_role)
      expect(defaulted.role).to eq(company.buyer_role)
    end

    it 'refuses inviting a current member' do
      customer = create_customer(email: 'customer3@example.com', store: company.store)
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(described_class.call(company: company, email: customer.email, require_acceptance: true)).to be_failure
    end
  end
end
