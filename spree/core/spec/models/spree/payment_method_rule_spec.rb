require 'spec_helper'

describe Spree::PaymentMethodRule, type: :model do
  use_record_fixtures

  it_behaves_like 'type labels'

  let(:store) { @default_store }
  let(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store) }
  let(:cart) { spree_carts(:filled) }

  describe 'validations' do
    it 'rejects unregistered types' do
      rule = described_class.new(payment_method: payment_method)
      rule.type = 'Kernel'

      expect(rule).not_to be_valid
      expect(rule.errors[:type]).to be_present
    end

    it 'allows one instance of each rule kind per method' do
      Spree::PaymentMethodRules::ChannelRule.create!(payment_method: payment_method)

      expect(Spree::PaymentMethodRules::ChannelRule.new(payment_method: payment_method)).not_to be_valid
    end
  end

  describe Spree::PaymentMethodRules::ChannelRule do
    let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }
    let(:other_channel) { Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: store) }

    it 'offers the method only on the listed channels and fails open when empty' do
      cart.update!(channel: channel)
      rule = described_class.new(payment_method: payment_method)
      expect(rule.eligible?(cart)).to be(true)

      rule.preferred_channel_ids = [channel.prefixed_id]
      expect(rule.eligible?(cart)).to be(true)

      rule.preferred_channel_ids = [other_channel.id]
      expect(rule.eligible?(cart)).to be(false)
    end

    it 'rejects channels of another store' do
      rule = described_class.new(payment_method: payment_method)
      foreign = Spree::Channel.create!(name: 'Channel 3', code: 'channel-3', store: spree_stores(:other))

      expect { rule.preferred_channel_ids = [foreign.id] }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe Spree::PaymentMethodRules::MarketRule do
    let(:market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        name: 'Market 1',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end
    let(:other_market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('DE')],
        name: 'Market 2',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end

    it 'offers the method only in the listed markets' do
      cart.update_columns(market_id: market.id)
      rule = described_class.new(payment_method: payment_method, preferred_market_ids: [market.id])
      expect(rule.eligible?(cart)).to be(true)

      rule.preferred_market_ids = [other_market.id]
      expect(rule.eligible?(cart)).to be(false)
    end
  end

  describe Spree::PaymentMethodRules::OrderTotalRule do
    it 'bounds the total inclusively, per currency' do
      rule = described_class.new(payment_method: payment_method)
      expect(rule.eligible?(cart)).to be(true)

      rule.preferred_min_totals = { 'USD' => cart.total.to_s }
      expect(rule.eligible?(cart)).to be(true)

      rule.preferred_min_totals = { 'USD' => (cart.total + 1).to_s }
      expect(rule.eligible?(cart)).to be(false)

      rule.preferred_min_totals = {}
      rule.preferred_max_totals = { 'USD' => (cart.total - 1).to_s }
      expect(rule.eligible?(cart)).to be(false)
    end

    it 'refuses a minimum above the maximum in one currency' do
      rule = described_class.new(payment_method: payment_method,
                                 preferred_min_totals: { 'USD' => '500' }, preferred_max_totals: { 'USD' => '100' })

      expect(rule).not_to be_valid
      expect(rule.errors.full_messages.join).to include('USD')
    end

    it 'refuses a negative total' do
      rule = described_class.new(payment_method: payment_method, preferred_max_totals: { 'USD' => '-1' })

      expect(rule).not_to be_valid
      expect(rule.errors.full_messages.join).to include('USD')
    end

    it 'leaves a currency with no threshold unrestricted' do
      rule = described_class.new(payment_method: payment_method, preferred_min_totals: { 'EUR' => '5000' })

      expect(rule.eligible?(cart)).to be(true)
    end
  end

  describe Spree::PaymentMethodRules::CustomerGroupRule do
    let(:group) { Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store) }
    let(:customer) { spree_customers(:jane) }

    it 'offers the method only to members of the listed groups, never to guests' do
      rule = described_class.new(payment_method: payment_method, preferred_customer_group_ids: [group.id])
      expect(rule.eligible?(cart)).to be(false)

      cart.update!(customer: customer)
      expect(rule.eligible?(cart)).to be(false)

      group.add_customers([customer.id])
      expect(rule.eligible?(cart)).to be(true)
    end
  end

  describe Spree::PaymentMethodRules::CompanyRule do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let(:division) { Spree::Company.create!(name: 'Division 1', kind: 'division', store: store, parent: company) }
    let(:other_company) { Spree::Company.create!(name: 'Acme Corp 2', store: store) }
    let(:member) do
      spree_customers(:jane).tap do |customer|
        Spree::CompanyMembership.create!(
          company: company,
          customer: customer
        )
      end
    end

    it 'requires a company purchase when no companies are listed' do
      rule = described_class.new(payment_method: payment_method)
      expect(rule.eligible?(cart)).to be(false)

      cart.update_columns(customer_id: member.id, company_id: company.id)
      expect(rule.eligible?(cart.reload)).to be(true)

      rule.preferred_company_orders_only = false
      cart.update_columns(company_id: nil)
      expect(rule.eligible?(cart.reload)).to be(true)
    end

    it 'reads the company a sole membership resolves to' do
      cart.update!(customer: spree_customers(:sam))
      Spree::CompanyMembership.create!(company: division, customer: cart.customer)
      rule = described_class.new(payment_method: payment_method, preferred_company_ids: [company.id])

      expect(rule.eligible?(cart.reload)).to be(true)
    end

    it 'matches a listed company or any company above the purchase' do
      rule = described_class.new(payment_method: payment_method, preferred_company_ids: [company.id])
      cart.update_columns(customer_id: member.id, company_id: division.id)
      expect(rule.eligible?(cart.reload)).to be(true)

      rule.preferred_company_ids = [other_company.id]
      expect(rule.eligible?(cart)).to be(false)
    end
  end
end
