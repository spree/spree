require 'spec_helper'

describe Spree::Calculator::PriceSack, type: :model do
  use_record_fixtures

  let(:calculator) do
    calculator = Spree::Calculator::PriceSack.new
    calculator.preferred_minimal_amount = 5
    calculator.preferred_normal_amount = 10
    calculator.preferred_discount_amount = 1
    calculator
  end
  let(:order) { spree_orders(:empty) }
  let(:shipment) { spree_fulfillments(:empty_parcel) }

  before { allow(shipment).to receive_messages amount: 10 }

  # Regression test for #714 and #739
  it 'computes with an order object' do
    expect(calculator.compute(order)).to eq(calculator.preferred_normal_amount)
  end

  # Regression test for #1156
  it 'computes with a shipment object' do
    expect(calculator.compute(shipment)).to eq(calculator.preferred_discount_amount)
  end

  # Regression test for #2055
  it 'computes the correct amount' do
    expect(calculator.compute(2)).to eq(calculator.preferred_normal_amount)
    expect(calculator.compute(6)).to eq(calculator.preferred_discount_amount)
  end
end
