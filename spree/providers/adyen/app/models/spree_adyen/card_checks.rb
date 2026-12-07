module SpreeAdyen
  # Turns the address (AVS) and security code (CVC) results Adyen reports in
  # `additionalData.avsResult` and `cvcResult` (e.g. "7 Both postal code and
  # address match") into the ActiveMerchant codes core's risk analysis reads.
  # Adyen sends them only when the merchant turns on Acquirer result.
  #
  # Code tables: https://docs.adyen.com/risk-management/avs-checks/ and
  # https://docs.adyen.com/development-resources/testing/result-codes/cvc-cvv-cid-result-codes
  module CardChecks
    # A result where the issuer did not check the address (unknown,
    # unavailable, not supported, no data, not checked, name only) is `nil`:
    # nothing was checked, so there is nothing to warn about. ActiveMerchant
    # has no code for one part failing while the other was not checked, nor
    # for a partial match, so those read as `N`, which is risky either way.
    #
    # Risky (`Spree::Payment::RISKY_AVS_CODES`): 1 A, 2 N, 6 Z, 10 N, 13 N,
    # 16 N, 17 N, 23 F, 26 N. Not risky: 7 Y, 9 B, 12 B, 14 P, 15 P, 19 P,
    # 20 V, 21 B, 24 H, 25 T.
    AVS_CODES = {
      '0' => nil, # Unknown
      '1' => 'A', # Address matches, postal code doesn't
      '2' => 'N', # Neither postal code nor address match
      '3' => nil, # AVS unavailable
      '4' => nil, # AVS not supported for this card type
      '5' => nil, # No AVS data provided
      '6' => 'Z', # Postal code matches, address doesn't
      '7' => 'Y', # Both postal code and address match
      '8' => nil, # Address not checked, postal code unknown
      '9' => 'B', # Address matches, postal code unknown
      '10' => 'N', # Address doesn't match, postal code unknown
      '11' => nil, # Postal code not checked, address unknown
      '12' => 'B', # Address matches, postal code not checked
      '13' => 'N', # Address doesn't match, postal code not checked
      '14' => 'P', # Postal code matches, address unknown
      '15' => 'P', # Postal code matches, address not checked
      '16' => 'N', # Postal code doesn't match, address unknown
      '17' => 'N', # Postal code doesn't match, address not checked
      '18' => nil, # Neither postal code nor address were checked
      '19' => 'P', # Name and postal code match
      '20' => 'V', # Name, address and postal code match
      '21' => 'B', # Name and address match
      '22' => nil, # Name matches
      '23' => 'F', # Postal code matches, name doesn't
      '24' => 'H', # Postal code and address match, name doesn't
      '25' => 'T', # Address matches, name doesn't
      '26' => 'N' # Neither postal code, address nor name match
    }.freeze

    # Only a match or a mismatch is recorded. "Not checked", "issuer not
    # certified" and "not provided" are `nil`; "not provided but required" is
    # ActiveMerchant's `S`, which is risky.
    CVV_CODES = {
      '0' => nil, # Unknown
      '1' => 'M', # Matches
      '2' => 'N', # Doesn't match
      '3' => nil, # Not checked
      '4' => 'S', # No CVC provided, but was required
      '5' => nil, # Issuer not certified for CVC
      '6' => nil # No CVC provided
    }.freeze

    # @param avs_result [String, nil] Adyen's `avsResult`
    # @param cvc_result [String, nil] Adyen's `cvcResult`
    # @return [Hash] +{ avs_response:, cvv_response_code:, cvv_response_message: }+
    def self.risk_codes(avs_result, cvc_result)
      cvv_response_code = CVV_CODES[number(cvc_result)]

      {
        avs_response: AVS_CODES[number(avs_result)],
        cvv_response_code: cvv_response_code,
        cvv_response_message: (cvc_result.to_s.sub(/\A\d+\s*/, '').presence if cvv_response_code)
      }
    end

    def self.number(result)
      result.to_s[/\A\d+/]
    end
    private_class_method :number
  end
end
