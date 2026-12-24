require 'spec_helper'

RSpec.describe SpreeAdyen::CardChecks do
  describe '.risk_codes' do
    {
      '0 Unknown' => nil,
      '1 Address matches, postal code doesn\'t' => 'A',
      '2 Neither postal code nor address match' => 'N',
      '3 AVS unavailable' => nil,
      '4 AVS not supported for this card type' => nil,
      '5 No AVS data provided' => nil,
      '6 Postal code matches, address doesn\'t match' => 'Z',
      '7 Both postal code and address match' => 'Y',
      '8 Address not checked, postal code unknown' => nil,
      '9 Address matches, postal code unknown' => 'B',
      '10 Address doesn\'t match, postal code unknown' => 'N',
      '11 Postal code not checked, address unknown' => nil,
      '12 Address matches, postal code not checked' => 'B',
      '13 Address doesn\'t match, postal code not checked' => 'N',
      '14 Postal code matches, address unknown' => 'P',
      '15 Postal code matches, address not checked' => 'P',
      '16 Postal code doesn\'t match, address unknown' => 'N',
      '17 Postal code doesn\'t match, address not checked' => 'N',
      '18 Neither postal code nor address were checked' => nil,
      '19 Name and postal code matches' => 'P',
      '20 Name, address and postal code matches' => 'V',
      '21 Name and address matches' => 'B',
      '22 Name matches' => nil,
      '23 Postal code matches, name doesn\'t match' => 'F',
      '24 Both postal code and address matches, name doesn\'t match' => 'H',
      '25 Address matches, name doesn\'t match' => 'T',
      '26 Neither postal code, address nor name matches' => 'N'
    }.each do |avs_result, code|
      it "reads avsResult #{avs_result.inspect} as #{code.inspect}" do
        expect(described_class.risk_codes(avs_result, nil)[:avs_response]).to eq(code)
      end
    end

    it 'covers every avsResult Adyen documents' do
      expect(described_class::AVS_CODES.keys).to eq(('0'..'26').to_a)
    end

    {
      '0 Unknown' => nil,
      '1 Matches' => 'M',
      '2 Doesn\'t match' => 'N',
      '3 Not checked' => nil,
      '4 No CVC/CVV provided, but was required' => 'S',
      '5 Issuer not certified for CVC/CVV' => nil,
      '6 No CVC/CVV provided' => nil
    }.each do |cvc_result, code|
      it "reads cvcResult #{cvc_result.inspect} as #{code.inspect}" do
        expect(described_class.risk_codes(nil, cvc_result)[:cvv_response_code]).to eq(code)
      end
    end

    it 'keeps Adyen\'s wording as the security code message' do
      expect(described_class.risk_codes('7', '1 Matches')).to eq(avs_response: 'Y', cvv_response_code: 'M', cvv_response_message: 'Matches')
    end

    it 'records nothing when Adyen reported no checks' do
      expect(described_class.risk_codes(nil, nil)).to eq(avs_response: nil, cvv_response_code: nil, cvv_response_message: nil)
    end

    it 'records nothing for a result it does not know' do
      expect(described_class.risk_codes('99 Something new', 'abc')).to eq(avs_response: nil, cvv_response_code: nil, cvv_response_message: nil)
    end

    it 'does not flag a payment whose postal code matched and street was not checked' do
      payment = Spree::Payment.new(**described_class.risk_codes('15 Postal code matches, address not checked', '1 Matches'))

      expect(payment.is_avs_risky?).to be(false)
      expect(payment.is_cvv_risky?).to be(false)
    end
  end
end
