# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::GatewayCustomer, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  describe '.for_provider' do
    let(:bogus_method) { Spree::PaymentMethod.create!(name: 'Test 1', type: 'Spree::Gateway::Bogus', store: store) }
    let(:check_method) { Spree::PaymentMethod.create!(name: 'Test 2', type: 'Spree::PaymentMethod::Check', store: store) }

    let!(:bogus_customer) do
      Spree::GatewayCustomer.create!(
        customer: spree_customers(:jane),
        profile_id: 'cus_1',
        payment_method: bogus_method
      )
    end
    let!(:check_customer) do
      Spree::GatewayCustomer.create!(
        customer: spree_customers(:sam),
        profile_id: 'cus_2',
        payment_method: check_method
      )
    end

    it 'returns only customers of the given provider' do
      expect(described_class.for_provider(Spree::Gateway::Bogus)).to contain_exactly(bogus_customer)
    end

    it 'accepts the provider as a string' do
      expect(described_class.for_provider('Spree::PaymentMethod::Check')).to contain_exactly(check_customer)
    end
  end
end
