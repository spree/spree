require 'spec_helper'

RSpec.describe Spree::PayoutProvider::System do
  let(:store) { @default_store }

  # The dashboard words its settle prompt on this: the built-in provider only
  # records the payout and leaves the bank transfer to the operator.
  describe '.sends_payouts?' do
    it 'is false' do
      expect(described_class.sends_payouts?).to be(false)
    end
  end

  describe '.to_api_hash' do
    it 'tells the settings picker it does not send payouts' do
      expect(described_class.to_api_hash(store)).to include(id: 'system', sends_payouts: false)
    end
  end
end
