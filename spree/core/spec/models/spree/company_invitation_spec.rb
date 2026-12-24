require 'spec_helper'

describe Spree::CompanyInvitation, type: :model do
  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  it 'normalizes the email' do
    invitation = Spree::CompanyInvitation.create!(company: company, email: ' Buyer@Example.COM ')

    expect(invitation.email).to eq('buyer@example.com')
  end

  it 'generates a token and a 30-day expiry' do
    invitation = Spree::CompanyInvitation.create!(email: 'colleague2@example.com', company: company)

    expect(invitation.token).to be_present
    expect(invitation.expires_at).to be_within(1.minute).of(30.days.from_now)
  end

  describe 'pending uniqueness' do
    it 'refuses a second pending invitation for the same email and node' do
      Spree::CompanyInvitation.create!(company: company, email: 'buyer@example.com')

      expect(Spree::CompanyInvitation.new(company: company, email: 'buyer@example.com')).not_to be_valid
    end

    it 'permits re-inviting after revocation' do
      Spree::CompanyInvitation.create!(company: company, email: 'buyer@example.com').revoke!

      expect(Spree::CompanyInvitation.new(company: company, email: 'buyer@example.com')).to be_valid
    end

    it 'permits re-inviting after expiry' do
      Spree::CompanyInvitation.create!(company: company, email: 'buyer@example.com').update!(expires_at: 1.day.ago)

      expect(Spree::CompanyInvitation.new(company: company, email: 'buyer@example.com')).to be_valid
    end

    it 'permits the same email at another node' do
      Spree::CompanyInvitation.create!(company: company, email: 'buyer@example.com')

      expect(Spree::CompanyInvitation.new(
               company: Spree::Company.create!(name: 'Acme Corp 2', store: store),
               email: 'buyer@example.com'
             )).to be_valid
    end
  end

  describe '#revoke!' do
    it 'stamps the revocation' do
      invitation = Spree::CompanyInvitation.create!(email: 'colleague11@example.com', company: company)

      expect(invitation.revoke!).to be(true)
      expect(invitation.reload).to be_revoked
      expect(invitation).not_to be_pending
    end

    it 'refuses on an accepted invitation' do
      invitation = Spree::CompanyInvitation.create!(email: 'colleague12@example.com', company: company)
      invitation.update!(accepted_at: Time.current)

      expect(invitation.revoke!).to be(false)
    end
  end

  it 'stops being pending once expired' do
    invitation = Spree::CompanyInvitation.create!(email: 'colleague13@example.com', company: company)
    invitation.update!(expires_at: 1.minute.ago)

    expect(invitation).not_to be_pending
    expect(described_class.pending).not_to include(invitation)
  end

  describe 'role' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 3') }

    it 'is Buyer when none is given' do
      expect(Spree::CompanyInvitation.create!(email: 'colleague14@example.com', company: company).role).to eq(company.buyer_role)
    end

    it "refuses another company's role" do
      invitation = Spree::CompanyInvitation.new(
        email: 'colleague4@example.com',
        company: company,
        role: Spree::Company.create!(name: 'Acme Corp 4').admin_role
      )

      expect(invitation).not_to be_valid
      expect(invitation.errors[:role]).to be_present
    end
  end

  it 'refuses inviting someone who is already a member' do
    company = Spree::Company.create!(name: 'Acme Corp 5')
    customer = Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      store: company.store,
      email: 'Member@Example.com'
    )
    Spree::CompanyMembership.create!(company: company, customer: customer)

    invitation = Spree::CompanyInvitation.new(company: company, email: 'member@example.com')

    expect(invitation).not_to be_valid
    expect(invitation.errors[:email]).to be_present
  end
end
