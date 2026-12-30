require 'spec_helper'

RSpec.describe SpreePaypalCheckout::CardChecks do
  describe '.risk_codes' do
    avs_cases = {
      'A' => 'A', 'B' => 'B', 'C' => 'C', 'D' => 'D', 'E' => nil, 'F' => 'Y', 'G' => nil, 'I' => nil,
      'M' => 'M', 'N' => 'N', 'P' => 'P', 'R' => nil, 'S' => nil, 'U' => nil, 'W' => 'W', 'X' => 'X',
      'Y' => 'Y', 'Z' => 'Z', 'Null' => nil, '0' => 'Y', '1' => 'N', '2' => 'N', '3' => nil, '4' => nil
    }

    avs_cases.each do |avs_code, code|
      it "reads avs_code #{avs_code.inspect} on a Visa as #{code.inspect}" do
        expect(described_class.risk_codes({ 'avs_code' => avs_code }, brand: 'VISA')[:avs_response]).to eq(code)
      end
    end

    it 'covers every avs_code PayPal documents' do
      expect(avs_cases.keys).to match_array(described_class::AVS_CODES.keys)
    end

    avs_cases.merge('D' => 'F', 'E' => 'H', 'F' => 'T', 'W' => 'N', 'X' => 'N').each do |avs_code, code|
      it "reads avs_code #{avs_code.inspect} on an American Express card as #{code.inspect}" do
        expect(described_class.risk_codes({ 'avs_code' => avs_code }, brand: 'AMEX')[:avs_response]).to eq(code)
      end
    end

    {
      'E' => nil, 'I' => nil, 'M' => 'M', 'N' => 'N', 'P' => nil, 'S' => nil, 'U' => nil, 'X' => nil,
      'All others' => nil, '0' => 'M', '1' => 'N', '2' => nil, '3' => nil, '4' => nil
    }.each do |cvv_code, code|
      it "reads cvv_code #{cvv_code.inspect} as #{code.inspect}" do
        expect(described_class.risk_codes({ 'cvv_code' => cvv_code })[:cvv_response_code]).to eq(code)
      end
    end

    it 'records nothing without a processor response, as for a PayPal wallet payment' do
      expect(described_class.risk_codes(nil)).to eq(avs_response: nil, cvv_response_code: nil)
    end

    it 'does not flag a payment whose postal code matched and street was not checked' do
      payment = Spree::Payment.new(**described_class.risk_codes({ 'avs_code' => 'P', 'cvv_code' => 'M' }))

      expect(payment.is_avs_risky?).to be(false)
      expect(payment.is_cvv_risky?).to be(false)
    end
  end
end
