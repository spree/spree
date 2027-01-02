require 'spec_helper'

RSpec.describe Spree::PaymentSessions::RefreshCompanyTax do
  use_record_fixtures

  let(:cart) { spree_carts(:filled) }

  it 'leaves a consumer cart alone' do
    expect(cart).not_to receive(:recalculate_totals!)

    expect(described_class.call(cart: cart)).to be_success
  end

  context 'with a cart for a company' do
    before { allow(cart).to receive(:company_legal_entity).and_return(Spree::Company.new) }

    it 'passes when the total stands' do
      cart.recalculate_totals!

      expect(described_class.call(cart: cart)).to be_success
    end

    it 'refuses once when the total moved, and keeps the new one' do
      cart.recalculate_totals!
      total = cart.total
      cart.update_columns(total: total + 5)

      result = described_class.call(cart: cart)
      expect(result).to be_failure
      expect(result.error.value).to include(code: 'cart_changed', current_total: total)
      expect(cart.reload.total).to eq(total)
      expect(described_class.call(cart: cart)).to be_success
    end
  end
end
