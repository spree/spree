# frozen_string_literal: true

require 'openssl'

module Spree
  # Signs requests with HTTP Message Signatures (RFC 9421) as the Universal
  # Commerce Protocol uses them: ECDSA signatures in raw `r||s` form, a
  # `sha-256` Content-Digest (RFC 9530) over the body, the label `sig1`, and
  # a `keyid` that names the signer's public JWK by its `kid`.
  # See https://ucp.dev/2026-08-25/specification/signatures/.
  #
  # Rails only signs, for order webhooks. Agents' signatures are checked by
  # `@spree/mcp`.
  #
  #   headers = Spree::HttpSignatures.sign(method: 'POST', url:, headers:, body:, key:, keyid:)
  module HttpSignatures
    LABEL = 'sig1'

    # Covered whenever the request carries them.
    CONDITIONAL_HEADERS = %w[ucp-agent idempotency-key].freeze

    # Set by the signer; any the caller passed, in any letter case, are dropped.
    GENERATED_HEADERS = %w[content-digest signature signature-input].freeze

    # The JWA algorithm for each curve a key may be on, by its OpenSSL name.
    ALGORITHMS = { 'prime256v1' => 'ES256', 'secp384r1' => 'ES384' }.freeze

    class << self
      # Signs a request. Covers the method, authority and path, the query when
      # there is one, `UCP-Agent` and `Idempotency-Key` when they are sent, and
      # any body through its Content-Digest and Content-Type, which a request
      # with a body must have.
      #
      # @param method [String] as it is sent; RFC 9421 signs it unchanged
      # @param url [String] the address the request is sent to
      # @param headers [Hash{String => String}] the headers it is sent with
      # @param body [String, nil]
      # @param key [OpenSSL::PKey::EC] the private key
      # @param keyid [String] the `kid` of the public key in the signer's profile
      # @return [Hash{String => String}] `headers` with `Content-Digest`,
      #   `Signature-Input` and `Signature` added
      def sign(method:, url:, headers:, key:, keyid:, body: nil, created: Time.current)
        algorithm = ALGORITHMS[key.group.curve_name] if key.is_a?(OpenSSL::PKey::EC)
        raise ArgumentError, 'Only P-256 and P-384 keys can sign' unless algorithm

        has_body = !body.to_s.empty?
        headers = headers.to_h.reject { |name, _value| GENERATED_HEADERS.include?(name.to_s.downcase) }
        headers = headers.merge('Content-Digest' => content_digest(body)) if has_body
        values = headers.transform_keys { |name| name.to_s.downcase }
        raise ArgumentError, 'A request with a body needs a Content-Type to sign' if has_body && values['content-type'].blank?

        uri = URI.parse(url)

        components = covered_components(uri: uri, has_body: has_body, values: values)
        signature_params = serialize_inner_list(components, 'created' => created.to_i, 'keyid' => keyid)
        base = signature_base(components, signature_params, method: method, uri: uri, values: values)
        signature = JWT::JWA.resolve(algorithm).sign(data: base, signing_key: key)

        headers.merge(
          'Signature-Input' => "#{LABEL}=#{signature_params}",
          'Signature' => "#{LABEL}=:#{Base64.strict_encode64(signature)}:"
        )
      end

      # @param body [String]
      # @return [String] the RFC 9530 `sha-256` Content-Digest value
      def content_digest(body)
        "sha-256=:#{Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(body.to_s))}:"
      end

      private

      def covered_components(uri:, has_body:, values:)
        components = %w[@method @authority @path]
        components << '@query' if uri.query.present?
        components.concat(CONDITIONAL_HEADERS.select { |name| values[name] })
        components.push('content-digest', 'content-type') if has_body
        components
      end

      # RFC 9421 §2.5: one line per covered component, then the parameters.
      def signature_base(components, signature_params, method:, uri:, values:)
        lines = components.map do |component|
          %("#{component}": #{component_value(component, method: method, uri: uri, values: values)})
        end
        lines << %("@signature-params": #{signature_params})
        lines.join("\n")
      end

      def component_value(component, method:, uri:, values:)
        case component
        when '@method' then method.to_s
        when '@authority' then authority(uri)
        when '@path' then uri.path.presence || '/'
        when '@query' then "?#{uri.query}"
        else values[component].to_s.strip
        end
      end

      def authority(uri)
        host = uri.host.downcase
        uri.port == uri.default_port ? host : "#{host}:#{uri.port}"
      end

      # An RFC 8941 inner list of strings with parameters, such as
      # `("@method" "@path");created=1;keyid="k"`.
      def serialize_inner_list(items, params)
        "(#{items.map { |item| quote(item) }.join(' ')})" +
          params.map { |name, value| ";#{name}=#{value.is_a?(Integer) ? value : quote(value)}" }.join
      end

      def quote(value)
        %("#{value.to_s.gsub(/["\\]/) { |char| "\\#{char}" }}")
      end
    end
  end
end
