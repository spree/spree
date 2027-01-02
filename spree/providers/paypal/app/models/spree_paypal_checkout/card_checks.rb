module SpreePaypalCheckout
  # Turns the address (AVS) and security code (CVV) results PayPal reports on
  # a card capture or authorization (`processor_response.avs_code` and
  # `cvv_code`) into the ActiveMerchant codes core's risk analysis reads.
  #
  # Code tables: the `processor_response` schema in
  # https://developer.paypal.com/api/orders/v2/schema.yaml
  module CardChecks
    # Visa, Mastercard and Discover letters are ActiveMerchant's, except `F`
    # (a UK match of street and postal code, a name mismatch in
    # ActiveMerchant). Maestro reports digits. A check the issuer did not run
    # (E, G, I, R, S, U, Maestro 3 and 4, "Null") is `nil`: nothing was
    # checked, so there is nothing to warn about. ActiveMerchant has no code
    # for Maestro's partial match, so it reads as `N`, which is risky.
    #
    # Risky (`Spree::Payment::RISKY_AVS_CODES`): A, C, N, W, Z, Maestro 1 and 2.
    # Not risky: B, D, F, M, P, X, Y, Maestro 0.
    AVS_CODES = {
      'A' => 'A', # Street matches, postal code doesn't
      'B' => 'B', # Street matches (international)
      'C' => 'C', # Nothing matches (international)
      'D' => 'D', # Street and postal code match (international)
      'E' => nil, # Not allowed for internet or phone transactions
      'F' => 'Y', # Street and postal code match (UK)
      'G' => nil, # Global unavailable
      'I' => nil, # International unavailable
      'M' => 'M', # Street and postal code match
      'N' => 'N', # Nothing matches
      'P' => 'P', # Postal code matches (international)
      'R' => nil, # Retry
      'S' => nil, # Service not supported
      'U' => nil, # Service unavailable
      'W' => 'W', # Nine-digit ZIP code matches, street doesn't
      'X' => 'X', # Street and nine-digit ZIP code match
      'Y' => 'Y', # Street and five-digit ZIP code match
      'Z' => 'Z', # Five-digit ZIP code matches, street doesn't
      'Null' => nil, # Maestro: no AVS response
      '0' => 'Y', # Maestro: all address information matches
      '1' => 'N', # Maestro: none of the address information matches
      '2' => 'N', # Maestro: part of the address information matches
      '3' => nil, # Maestro: no address information was sent
      '4' => nil # Maestro: not checked, or no answer from the acquirer
    }.freeze

    # American Express gives some letters other meanings: D, E and F name a
    # cardholder name mismatch, and W and X mean nothing matched.
    AMEX_AVS_CODES = AVS_CODES.merge(
      'D' => 'F', # Postal code matches, name doesn't
      'E' => 'H', # Street and postal code match, name doesn't
      'F' => 'T', # Street matches, name doesn't
      'W' => 'N', # Name, street and postal code don't match
      'X' => 'N' # Name, street and postal code don't match
    ).freeze

    # Only a match or a mismatch is recorded; an error, "not processed",
    # "not supported", "issuer not certified" or "no response" is `nil`.
    CVV_CODES = {
      'M' => 'M', # Matches
      'N' => 'N', # Doesn't match
      '0' => 'M', # Maestro: matches
      '1' => 'N' # Maestro: doesn't match
    }.freeze

    # @param processor_response [Hash, nil] a capture's or authorization's `processor_response`
    # @param brand [String, nil] the card's brand as PayPal names it, e.g. `AMEX`
    # @return [Hash] +{ avs_response:, cvv_response_code: }+
    def self.risk_codes(processor_response, brand: nil)
      processor_response = processor_response.to_h
      avs_codes = brand.to_s.casecmp?('AMEX') ? AMEX_AVS_CODES : AVS_CODES

      {
        avs_response: avs_codes[processor_response['avs_code'].to_s],
        cvv_response_code: CVV_CODES[processor_response['cvv_code'].to_s]
      }
    end
  end
end
