module Spree
  module ImportPresets
    module Shopify
      # Shopify's customer export, in its current headers ("Default Address
      # City") and its older ones ("City"). Totals, SMS consent, notes and
      # tax exemption are left unmapped. Passwords never leave Shopify.
      class Customers < Spree::ImportPreset
        self.key = 'shopify'
        self.import_type = 'Spree::Imports::Customers'

        SIGNATURE_HEADERS = ['total spent', 'total orders', 'accepts email marketing', 'accepts marketing', 'tax exempt'].freeze

        class << self
          def detect(headers)
            normalized = headers.map { |header| header.to_s.downcase.strip }
            return 0 unless normalized.include?('email')

            (normalized & SIGNATURE_HEADERS).size >= 2 ? 10 : 0
          end

          def columns
            {
              'email' => ['Email'],
              'first_name' => ['First Name'],
              'last_name' => ['Last Name'],
              'phone' => ['Phone', 'Default Address Phone'],
              'tags' => ['Tags'],
              'accepts_email_marketing' => ['Accepts Email Marketing', 'Accepts Marketing'],
              'company' => ['Default Address Company', 'Company'],
              'address1' => ['Default Address Address1', 'Address1'],
              'address2' => ['Default Address Address2', 'Address2'],
              'city' => ['Default Address City', 'City'],
              'province_code' => ['Default Address Province Code', 'Province Code'],
              'country_code' => ['Default Address Country Code', 'Country Code'],
              'zip' => ['Default Address Zip', 'Zip']
            }
          end
        end

        # Spreadsheet exports prefix phone numbers and postal codes with an
        # apostrophe so leading zeros survive; it is not part of the value.
        def transform(attributes, _raw_row)
          attributes.to_h do |field, value|
            value = value.to_s.strip.delete_prefix("'") if value.is_a?(String) && %w[phone zip].include?(field)
            [field, value]
          end
        end
      end
    end
  end
end
