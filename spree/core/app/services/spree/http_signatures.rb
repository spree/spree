# frozen_string_literal: true

require 'openssl'

module Spree
  # HTTP Message Signatures (RFC 9421) as the Universal Commerce Protocol
  # uses them: ECDSA signatures in raw `r||s` form, a `sha-256`
  # Content-Digest (RFC 9530) over the body, the label `sig1`, and the
  # public keys published as JWKs, matched by `keyid` to `kid`.
  # See https://ucp.dev/2026-08-25/specification/signatures/.
  #
  #   headers = Spree::HttpSignatures.sign(method: 'POST', url:, headers:, body:, key:, keyid:)
  #   Spree::HttpSignatures.verify(method:, url:, headers:, body:, keys: profile['keys']).verified?
  module HttpSignatures
    LABEL = 'sig1'

    # Signed whenever the request carries them, and required of a request
    # that does.
    CONDITIONAL_HEADERS = %w[ucp-agent idempotency-key].freeze

    # A signature created further in the future than this is refused.
    CLOCK_SKEW = 60
    # A signature older than this is refused when it says when it was made.
    # UCP makes `created` optional and leaves replay protection to the
    # idempotency key, so one without it is still accepted.
    MAX_AGE = 300

    # The JWA algorithm for each curve a key may be on, by its JWK and its
    # OpenSSL name.
    ALGORITHMS = { 'P-256' => 'ES256', 'P-384' => 'ES384' }.freeze
    # The RFC 9421 name a signer may give in `alg`, by JWA algorithm.
    RFC9421_ALGORITHMS = { 'ES256' => 'ecdsa-p256-sha256', 'ES384' => 'ecdsa-p384-sha384' }.freeze
    OPENSSL_CURVES = { 'prime256v1' => 'P-256', 'secp384r1' => 'P-384' }.freeze

    # @!attribute keyid [String, nil] the key that verified the request
    # @!attribute error [Symbol, nil] the UCP error code: `:signature_missing`,
    #   `:signature_invalid`, `:key_not_found`, `:digest_mismatch` or
    #   `:algorithm_unsupported`
    Verification = Data.define(:keyid, :error) do
      def initialize(keyid: nil, error: nil)
        super
      end

      def verified?
        error.nil? && keyid.present?
      end
    end

    class Invalid < StandardError
      attr_reader :code

      def initialize(code)
        @code = code
        super(code.to_s)
      end
    end
    private_constant :Invalid

    class << self
      # Signs a request. Covers the method, authority and path, the query when
      # there is one, `UCP-Agent` and `Idempotency-Key` when they are sent, and
      # the body through its Content-Digest and Content-Type.
      #
      # @param method [String]
      # @param url [String] the address the request is sent to
      # @param headers [Hash{String => String}] the headers it is sent with
      # @param body [String, nil]
      # @param key [OpenSSL::PKey::EC] the private key
      # @param keyid [String] the `kid` of the public key in the signer's profile
      # @return [Hash{String => String}] `headers` with `Content-Digest`,
      #   `Signature-Input` and `Signature` added
      def sign(method:, url:, headers:, key:, keyid:, body: nil, created: Time.current)
        algorithm = ALGORITHMS[OPENSSL_CURVES[key.group.curve_name]] if key.is_a?(OpenSSL::PKey::EC)
        raise ArgumentError, 'Only P-256 and P-384 keys can sign' unless algorithm

        headers = headers.to_h.merge('Content-Digest' => content_digest(body)) if body.present?
        lookup = header_lookup(headers)
        uri = URI.parse(url)

        components = required_components(uri: uri, body: body, lookup: lookup)

        params = { 'created' => created.to_i, 'keyid' => keyid }
        signature_params = StructuredFields.serialize_inner_list(components, params)
        base = signature_base(components, signature_params, method: method, uri: uri, lookup: lookup)
        signature = JWT::JWA.resolve(algorithm).sign(data: base, signing_key: key)

        headers.merge(
          'Signature-Input' => "#{LABEL}=#{signature_params}",
          'Signature' => "#{LABEL}=:#{Base64.strict_encode64(signature)}:"
        )
      end

      # Verifies a request against a signer's public keys. The request passes
      # when one of its signatures verifies, as UCP asks.
      #
      # @param method [String]
      # @param url [String] the address the request was sent to
      # @param headers [Hash, ActionDispatch::Http::Headers]
      # @param body [String, nil]
      # @param keys [Array<Hash>] the JWKs from the signer's profile
      # @return [Verification]
      def verify(method:, url:, headers:, body:, keys:)
        lookup = header_lookup(headers)
        inputs = StructuredFields.parse_dictionary(lookup.call('signature-input').to_s)
        signatures = StructuredFields.parse_dictionary(lookup.call('signature').to_s)
        return Verification.new(error: :signature_missing) if inputs.empty? || signatures.empty?

        uri = URI.parse(url)
        keys = Array(keys).grep(Hash).map(&:stringify_keys)
        error = :signature_missing
        inputs.each do |label, (components, params)|
          signature, = signatures[label]
          next unless components.is_a?(Array) && signature.is_a?(StructuredFields::Bytes)

          begin
            keyid = verify_one(components, params, signature.value, method: method, uri: uri, body: body, lookup: lookup, keys: keys)
            return Verification.new(keyid: keyid)
          rescue Invalid => e
            error = e.code
          end
        end
        Verification.new(error: error)
      rescue StructuredFields::ParseError, URI::InvalidURIError, ArgumentError, EncodingError
        Verification.new(error: :signature_invalid)
      end

      # @param body [String]
      # @return [String] the RFC 9530 `sha-256` Content-Digest value
      def content_digest(body)
        "sha-256=:#{Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(body.to_s))}:"
      end

      private

      def verify_one(components, params, signature, method:, uri:, body:, lookup:, keys:)
        keyid = params['keyid']
        raise Invalid, :signature_invalid unless keyid.is_a?(String) && components.all?(String)
        raise Invalid, :signature_invalid unless (required_components(uri: uri, body: body, lookup: lookup) - components).empty?
        raise Invalid, :signature_invalid unless fresh?(params)

        jwk = keys.find { |candidate| candidate['kid'] == keyid && signing_key?(candidate) }
        raise Invalid, :key_not_found unless jwk

        public_key, algorithm = public_key_from(jwk)
        raise Invalid, :algorithm_unsupported if params.key?('alg') && params['alg'] != RFC9421_ALGORITHMS[algorithm]
        raise Invalid, :digest_mismatch if components.include?('content-digest') && !digest_matches?(lookup.call('content-digest'), body)

        signature_params = StructuredFields.serialize_inner_list(components, params)
        base = signature_base(components, signature_params, method: method, uri: uri, lookup: lookup)
        raise Invalid, :signature_invalid unless JWT::JWA.resolve(algorithm).verify(data: base, signature: signature, verification_key: public_key)

        keyid
      rescue OpenSSL::PKey::PKeyError, ArgumentError, JWT::JWKError, JWT::DecodeError, StructuredFields::ParseError
        raise Invalid, :signature_invalid
      end

      # A Content-Digest may list several algorithms (RFC 9530); the
      # `sha-256` one is checked.
      def digest_matches?(header, body)
        digest, = StructuredFields.parse_dictionary(header.to_s)['sha-256']
        digest.is_a?(StructuredFields::Bytes) && digest.value == OpenSSL::Digest::SHA256.digest(body.to_s)
      end

      # What a signature must cover: the request line, the query when there
      # is one, the UCP headers the request carries, and the body's digest and
      # media type.
      def required_components(uri:, body:, lookup:)
        components = %w[@method @authority @path]
        components << '@query' if uri.query.present?
        components.concat(CONDITIONAL_HEADERS.select { |name| lookup.call(name) })
        components << 'content-digest' if body.present?
        components << 'content-type' if body.present? && lookup.call('content-type')
        components
      end

      def fresh?(params)
        now = Time.current.to_i
        return false if params['created'].is_a?(Integer) && !params['created'].between?(now - MAX_AGE, now + CLOCK_SKEW)
        return false if params['expires'].is_a?(Integer) && params['expires'] < now

        true
      end

      # A key marked for encryption, or whose operations leave out verifying,
      # is not one a signer signs with.
      def signing_key?(jwk)
        return false if jwk['use'].present? && jwk['use'] != 'sig'

        jwk['key_ops'].nil? || Array(jwk['key_ops']).include?('verify')
      end

      def public_key_from(jwk)
        algorithm = ALGORITHMS[jwk['crv']] if jwk['kty'] == 'EC'
        raise Invalid, :algorithm_unsupported unless algorithm
        raise Invalid, :signature_invalid unless jwk['x'].is_a?(String) && jwk['y'].is_a?(String)

        [JWT::JWK.import(jwk.slice('kty', 'crv', 'x', 'y').symbolize_keys).verify_key, algorithm]
      end

      # RFC 9421 §2.5: one line per covered component, then the parameters.
      def signature_base(components, signature_params, method:, uri:, lookup:)
        lines = components.map do |component|
          %("#{component}": #{component_value(component, method: method, uri: uri, lookup: lookup)})
        end
        lines << %("@signature-params": #{signature_params})
        lines.join("\n")
      end

      def component_value(component, method:, uri:, lookup:)
        case component
        when '@method' then method.to_s.upcase
        when '@authority' then authority(uri)
        when '@path' then uri.path.presence || '/'
        when '@query' then "?#{uri.query}"
        when '@target-uri' then uri.to_s
        when '@scheme' then uri.scheme.downcase
        else
          raise Invalid, :signature_invalid if component.start_with?('@')

          value = lookup.call(component)
          raise Invalid, :signature_invalid if value.nil?

          value.to_s.strip
        end
      end

      def authority(uri)
        host = uri.host.downcase
        uri.port == uri.default_port ? host : "#{host}:#{uri.port}"
      end

      def header_lookup(headers)
        if headers.is_a?(ActionDispatch::Http::Headers)
          ->(name) { headers[name] }
        else
          normalized = headers.to_h.transform_keys { |name| name.to_s.downcase }
          ->(name) { normalized[name] }
        end
      end
    end
  end
end
