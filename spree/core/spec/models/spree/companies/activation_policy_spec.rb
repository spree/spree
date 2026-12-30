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

    context 'when a customer registered the company' do
      before do
        stub_store_preferences(require_customer_email_confirmation: true)
        root.update!(registered_by: customer)
        Spree::CompanyMembership.create!(company: root, customer: customer, role: root.admin_role)
      end

      it 'holds the company and its divisions back until they confirm their email' do
        expect(policy.active?(root)).to be(false)
        expect(policy.active?(division)).to be(false)

        customer.update!(email_confirmed_at: Time.current)

        expect(policy.active?(Spree::Company.find(root.id))).to be(true)
        expect(policy.active?(Spree::Company.find(division.id))).to be(true)
      end

      it 'stops the company again when they change their email' do
        customer.update!(email_confirmed_at: Time.current)
        customer.update!(email: 'changed@example.com')

        expect(policy.active?(root)).to be(false)
      end

      it 'keeps trading when they only change the capitals of their email' do
        customer.update!(email_confirmed_at: Time.current)
        customer.update!(email: customer.email.upcase)

        expect(policy.active?(root)).to be(true)
      end

      it 'leaves their membership alone when the company gets another registrant' do
        membership = root.memberships.find_by!(customer: customer)
        company = Spree::Company.find(root.id)
        policy.active?(company)
        company.update!(registered_by: create_customer(email: 'successor@example.com'))

        expect(membership.reload.customer).to eq(customer)
      end

      it 'does not depend on a registrant who left the company' do
        root.memberships.destroy_all

        expect(policy.active?(Spree::Company.find(root.id))).to be(true)
      end

      it 'does not ask when the store does not require it' do
        stub_store_preferences(require_customer_email_confirmation: false)

        expect(policy.active?(root)).to be(true)
      end

      it 'leaves a company alone that was registered before the store required it' do
        root.update!(created_at: 2.days.ago)
        stub_store_preferences(require_customer_email_confirmation: true,
                               customer_email_confirmation_required_since: 1.day.ago.iso8601(6))

        expect(policy.active?(root)).to be(true)
      end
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

    context 'when the customer who registered the company has not confirmed their email' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 54', store: store, registered_by: customer) }

      before do
        stub_store_preferences(require_customer_email_confirmation: true)
        Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)
      end

      it 'asks them to confirm it, before or after staff approve the company' do
        %w[pending active].each do |status|
          company.update!(status: status)
          expect(policy.pricing_access_code(user: customer, store: store)).to eq('email_confirmation_required'), status
        end
      end

      it 'does not ask when confirming would not bring the company back' do
        company.update!(status: 'suspended')

        expect(policy.pricing_access_code(user: customer, store: store)).to eq('company_required')
      end

      # Someone else's email is not theirs to confirm.
      it 'tells a colleague to wait' do
        colleague = create_customer(email: 'colleague@example.com')
        Spree::CompanyMembership.create!(company: company, customer: colleague)

        expect(policy.pricing_access_code(user: colleague, store: store)).to eq('approval_pending')
      end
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
