require 'spec_helper'

RSpec.describe Spree::Companies::ActivationPolicy, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:policy) { described_class.new }
  let(:customer) { spree_customers(:jane) }

  describe '#active?' do
    let(:root) { Spree::Company.create!(name: 'Acme Corp 50', store: store) }
    let(:division) { Spree::Company.create!(name: 'Acme Corp 51', store: store, kind: 'division', parent: root) }

    it 'activates a company staff create' do
      expect(policy.active?(division)).to be(true)
    end

    it 'answers no for every status but active' do
      (Spree::Company.statuses - ['active']).each do |status|
        root.status = status
        expect(policy.active?(root)).to be(false), status
      end
    end

    it 'stops a division when a company above it stops' do
      root.update!(status: 'suspended')

      expect(policy.active?(division.reload)).to be(false)
    end

    it 'leaves the parent trading when only a division stops' do
      division.update!(status: 'suspended')

      expect(policy.active?(root)).to be(true)
    end
  end

  describe '#pricing_access_code' do
    it 'asks a guest to sign in' do
      expect(policy.pricing_access_code(user: nil, store: store)).to eq('login_required')
    end

    it 'asks a customer without a company to join one' do
      expect(policy.pricing_access_code(user: customer, store: store)).to eq('company_required')
    end

    it 'answers nil for a member of an active company' do
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 21', store: store), customer: customer)

      expect(policy.pricing_access_code(user: customer, store: store)).to be_nil
    end

    it 'tells a member their company is waiting for approval' do
      company = Spree::Company.create!(name: 'Acme Corp 52', store: store, status: 'pending')
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(policy.pricing_access_code(user: customer, store: store)).to eq('approval_pending')
    end

    it 'does not call a denied company pending' do
      company = Spree::Company.create!(name: 'Acme Corp 53', store: store, status: 'denied')
      Spree::CompanyMembership.create!(company: company, customer: customer)

      expect(policy.pricing_access_code(user: customer, store: store)).to eq('company_required')
    end

    # Left over from an installation that ran several stores.
    it 'does not count a membership in another store' do
      other_company = Spree::Company.create!(name: 'Acme Corp 22', store: spree_stores(:other))
      Spree::CompanyMembership.new(company: other_company, customer: customer, role: other_company.buyer_role).save!(validate: false)

      expect(policy.pricing_access_code(user: customer, store: store)).to eq('company_required')
    end

    it 'requires standing over an ACTIVE company, not just any standing' do
      company = Spree::Company.create!(name: 'Acme Corp 23', store: store)
      Spree::CompanyMembership.create!(company: company, customer: customer)

      with_company_activation_policy(inactive: [company]) do
        code = Spree.company_activation_policy.
               pricing_access_code(user: customer, store: store)

        expect(code).to eq('company_required')
      end
    end

    # Prices are for buyers, as `sole_standing_for` and the cart have it.
    it 'withholds prices from a member whose role cannot buy' do
      company = Spree::Company.create!(name: 'Acme Corp 40', store: store)
      viewer = company.roles.create!(name: 'viewer', permissions: %w[read_company_profile])
      Spree::CompanyMembership.create!(company: company, customer: customer, role: viewer)

      expect(policy.pricing_access_code(user: customer, store: store)).to eq('company_required')
    end

    # A conforming policy suspends whole subtrees, so a member's standing
    # over a division must not slip past a suspended root.
    it 'stays gated when only the root of the tree is suspended' do
      root = Spree::Company.create!(name: 'Acme Corp 24', store: store)
      division = Spree::Company.create!(name: 'Acme Corp 25', store: store, kind: 'division', parent: root)
      Spree::CompanyMembership.create!(company: division, customer: customer)

      with_company_activation_policy(inactive: [root]) do
        code = Spree.company_activation_policy.
               pricing_access_code(user: customer, store: store)

        expect(code).to eq('company_required')
      end
    end
  end
end
