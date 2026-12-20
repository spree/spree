require 'spec_helper'

describe Spree::Companies::AddMember do
  let(:store) { @default_store }
  let(:company) { create(:company, store: store) }

  context 'when the email matches an existing customer' do
    let!(:customer) { create(:customer, email: 'buyer@example.com') }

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
      create(:company_membership, company: company, customer: customer)

      expect(described_class.call(company: company, email: 'buyer@example.com')).to be_failure
    end
  end

  context 'when given a customer' do
    let(:customer) { create(:customer) }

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
      inviter = create(:customer)

      result = described_class.call(company: company, email: 'new@example.com', inviter: inviter)

      expect(result.value.inviter).to eq(inviter)
    end

    it 'refuses a duplicate pending invitation' do
      create(:company_invitation, company: company, email: 'new@example.com')

      expect(described_class.call(company: company, email: 'new@example.com')).to be_failure
    end
  end

  describe 'role' do
    let(:company) { create(:company) }

    it 'gives a known customer the role asked for' do
      customer = create(:customer, store: company.store)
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
      customer = create(:customer, store: company.store)
      create(:company_membership, company: company, customer: customer)

      expect(described_class.call(company: company, email: customer.email, require_acceptance: true)).to be_failure
    end
  end
end
