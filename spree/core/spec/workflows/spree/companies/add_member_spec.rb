require 'spec_helper'

describe Spree::Companies::AddMember do
  use_record_fixtures

  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  context 'when the email matches an existing customer' do
    let!(:customer) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'buyer@example.com'
      )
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

    it 'refuses a duplicate pending invitation' do
      Spree::CompanyInvitation.create!(company: company, email: 'new@example.com')

      expect(described_class.call(company: company, email: 'new@example.com')).to be_failure
    end
  end

  describe 'role' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 2') }

    it 'gives a known customer the role asked for' do
      customer = Spree.customer_class.create!(
        email: 'customer2@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: company.store
      )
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
      customer = Spree.customer_class.create!(
        email: 'customer3@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: company.store
      )
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(described_class.call(company: company, email: customer.email, require_acceptance: true)).to be_failure
    end
  end
end
