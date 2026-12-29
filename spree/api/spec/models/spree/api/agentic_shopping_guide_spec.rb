require 'spec_helper'

RSpec.describe Spree::Api::AgenticShoppingGuide do
  use_record_fixtures :catalog

  subject(:guide) { described_class.new(store) }

  let(:store) { spree_stores(:other) }
  let(:discovery_problem) { nil }

  before do
    store.update!(preferred_storefront_url: 'https://shop.example.com')
    allow_any_instance_of(Spree::Api::AgentDiscovery).to receive(:check).
      and_return(Spree::Api::AgentDiscovery::Result.new(problem: discovery_problem, checked_at: Time.current))
  end

  def step(key)
    guide.steps.find { |step| step.key == key }
  end

  def codes(key)
    step(key).requirements.map(&:code)
  end

  it 'answers every step in order' do
    expect(guide.steps.map(&:key)).to eq(described_class::STEPS)
  end

  describe 'the storefront' do
    it 'is done when agents can find the store' do
      expect(guide.agent_address).to eq('https://shop.example.com/mcp')
      expect(step('storefront').status).to eq('done')
    end

    context 'with an allowed origin but no storefront URL' do
      before do
        store.update!(preferred_storefront_url: nil)
        store.allowed_origins.create!(origin: 'https://origin.example.com')
      end

      it 'has no address and never asks a storefront' do
        expect_any_instance_of(Spree::Api::AgentDiscovery).not_to receive(:check)

        expect(guide.agent_address).to be_nil
        expect(guide.checked_at).to be_nil
        expect(step('storefront').status).to eq('needs_action')
        expect(codes('storefront')).to eq(['storefront_url_missing'])
      end
    end

    context 'when the storefront lacks the agent routes' do
      let(:discovery_problem) { 'agent_routes_missing' }

      it 'names what is missing and links the upgrade guide' do
        requirement = step('storefront').requirements.sole

        expect(step('storefront').status).to eq('needs_action')
        expect([requirement.code, requirement.status, requirement.url]).to eq(['agent_routes_missing', 'unmet', described_class::UPGRADE_GUIDE_URL])
        expect(requirement.message).to include('Update it to the latest version')
      end
    end
  end

  describe 'what agents can tell shoppers' do
    it 'stays optional while policies are blank and there is no delivery method' do
      expect(step('shopper_information').status).to eq('optional')
      expect(codes('shopper_information')).to eq(%w[policies_missing delivery_methods_missing])
    end

    it 'stays optional while some policies are blank' do
      store.policies.first.update!(body: 'Returns within 30 days')

      expect(step('shopper_information').status).to eq('optional')
      expect(codes('shopper_information')).to eq(%w[policies_blank delivery_methods_missing])
    end

    it 'is done with every policy written and a delivery method shoppers see' do
      store.policies.each { |policy| policy.update!(body: 'Returns within 30 days') }
      create_delivery_method(name: 'Courier', store: store, storefront_visible: true)

      expect(step('shopper_information').status).to eq('done')
    end
  end

  describe 'payment' do
    let!(:check) { Spree::PaymentMethod::Check.create!(name: 'Check', store: store) }

    it 'is optional when agents cannot pay with any method' do
      expect(step('payment').status).to eq('optional')
      expect(guide.payment_methods.map(&:status)).to eq(['optional'])
    end

    it 'leaves out methods the storefront does not offer, and store credit' do
      Spree::Gateway::Bogus.create!(name: 'Inactive', store: store, active: false)
      Spree::PaymentMethod::Check.create!(name: 'Back office', store: store, storefront_visible: false)
      Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', store: store)

      expect(guide.payment_methods.map(&:payment_method)).to eq([check])
    end

    context 'with a method that supports agent payments' do
      let!(:bogus) { Spree::Gateway::Bogus.create!(name: 'Credit Card', store: store) }
      let(:setup) { guide.payment_methods.find { |candidate| candidate.payment_method == bogus } }

      it 'needs action until the switch is on' do
        expect(setup.status).to eq('needs_action')
        expect(step('payment').status).to eq('needs_action')
      end

      it 'is done once the switch is on, whatever is optional or unknown' do
        bogus.update!(agent_payments_enabled: true)
        allow_any_instance_of(Spree::Gateway::Bogus).to receive(:agent_payment_requirements).and_return(
          %w[met optional unknown].map { |status| Spree::AgentPayments::Requirement.new(code: status, status: status, message: status) }
        )

        expect(setup.status).to eq('done')
        expect(setup.requirements.size).to eq(3)
        expect(step('payment').status).to eq('done')
      end

      it 'needs action when a requirement lapses with the switch on' do
        bogus.update!(agent_payments_enabled: true)
        allow_any_instance_of(Spree::Gateway::Bogus).to receive(:agent_payment_requirements).and_raise(Spree::Core::GatewayError, 'Key revoked')

        expect(setup.status).to eq('needs_action')
        expect(setup.requirements.map { |requirement| [requirement.code, requirement.message] }).to eq([['provider_unavailable', 'Key revoked']])
      end
    end
  end
end
