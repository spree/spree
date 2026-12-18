# frozen_string_literal: true

require 'strscan'

module Spree
  module HttpSignatures
    # The part of Structured Field Values (RFC 8941) that `Signature-Input`
    # and `Signature` use: a dictionary whose members are inner lists of
    # strings or byte sequences, each with parameters.
    module StructuredFields
      class ParseError < StandardError; end

      Bytes = Data.define(:value)

      KEY = /[a-z*][a-z0-9_\-.*]*/
      TOKEN = %r{[A-Za-z*][!#$%&'*+\-.^_`|~:/0-9A-Za-z]*}

      class << self
        # @param input [String]
        # @return [Hash{String => Array(Object, Hash)}] each member's value and
        #   its parameters; an inner list's value is an Array of its items
        def parse_dictionary(input)
          scanner = StringScanner.new(input.to_s.strip)
          members = {}
          until scanner.eos?
            key = scanner.scan(KEY) || raise(ParseError, 'Expected a key')
            if scanner.skip('=')
              value = scanner.check(/\(/) ? parse_inner_list(scanner) : parse_bare_item(scanner)
              members[key] = [value, parse_parameters(scanner)]
            else
              members[key] = [true, parse_parameters(scanner)]
            end
            scanner.skip(/[ \t]*/)
            break if scanner.eos?

            scanner.skip(',') || raise(ParseError, 'Expected a comma')
            scanner.skip(/[ \t]*/)
            raise ParseError, 'Trailing comma' if scanner.eos?
          end
          members
        end

        # @param items [Array<String>] the covered components
        # @param params [Hash{String => String, Integer, true}]
        # @return [String] e.g. `("@method" "@path");created=1;keyid="k"`
        def serialize_inner_list(items, params)
          "(#{items.map { |item| serialize_bare_item(item) }.join(' ')})" +
            params.map { |key, value| value == true ? ";#{key}" : ";#{key}=#{serialize_bare_item(value)}" }.join
        end

        private

        def parse_inner_list(scanner)
          scanner.skip('(')
          items = []
          loop do
            scanner.skip(/ */)
            break if scanner.skip(')')

            items << parse_bare_item(scanner)
            parse_parameters(scanner)
            raise ParseError, 'Expected a space or )' unless scanner.check(/[ )]/)
          end
          items
        end

        def parse_parameters(scanner)
          params = {}
          while scanner.skip(';')
            scanner.skip(/ */)
            key = scanner.scan(KEY) || raise(ParseError, 'Expected a parameter key')
            params[key] = scanner.skip('=') ? parse_bare_item(scanner) : true
          end
          params
        end

        def parse_bare_item(scanner)
          if scanner.skip('"')
            parse_string(scanner)
          elsif scanner.skip(':')
            encoded = scanner.scan(%r{[A-Za-z0-9+/=]*}) || ''
            scanner.skip(':') || raise(ParseError, 'Unterminated byte sequence')
            # RFC 8941 §4.2.7: missing `=` padding is accepted.
            Bytes.new(Base64.strict_decode64(encoded.ljust((encoded.length + 3) / 4 * 4, '=')))
          elsif (number = scanner.scan(/-?\d{1,15}(?!\.)/))
            number.to_i
          elsif scanner.skip('?1')
            true
          elsif scanner.skip('?0')
            false
          elsif (token = scanner.scan(TOKEN))
            token.to_sym
          else
            raise ParseError, 'Unknown item'
          end
        rescue ArgumentError
          raise ParseError, 'Invalid byte sequence'
        end

        def parse_string(scanner)
          value = +''
          loop do
            raise ParseError, 'Unterminated string' if scanner.eos?

            char = scanner.getch
            case char
            when '"' then return value
            when '\\'
              escaped = scanner.getch
              raise ParseError, 'Invalid escape' unless ['"', '\\'].include?(escaped)

              value << escaped
            else
              raise ParseError, 'Invalid character' unless char.ord.between?(0x20, 0x7e)

              value << char
            end
          end
        end

        def serialize_bare_item(value)
          case value
          when Integer, Symbol then value.to_s
          when Bytes then ":#{Base64.strict_encode64(value.value)}:"
          else %("#{value.to_s.gsub(/["\\]/) { |char| "\\#{char}" }}")
          end
        end
      end
    end
  end
end
