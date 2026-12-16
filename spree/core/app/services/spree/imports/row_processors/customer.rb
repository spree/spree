module Spree
  module Imports
    module RowProcessors
      class Customer < Base
        self.writes_custom_fields = true

        # One transaction, so a row refused for a custom field value leaves no
        # customer or address behind. An empty custom field cell leaves the
        # value alone, like every other empty cell of a customer row.
        def process!
          Spree.customer_class.transaction do
            user = find_or_initialize_user
            assign_user_attributes(user)
            assign_address(user) if address_fields_present?
            user.save!
            assign_custom_fields(user, clear_blank: false)
            user
          end
        end

        private

        def find_or_initialize_user
          email = attributes['email'].to_s.strip.downcase
          raise ArgumentError, 'Email is required' if email.blank?

          Spree.customer_class.find_or_initialize_by(email: email)
        end

        def assign_user_attributes(user)
          user.first_name = attributes['first_name'].strip if attributes['first_name'].present?
          user.last_name = attributes['last_name'].strip if attributes['last_name'].present?
          user.phone = attributes['phone'].strip if attributes['phone'].present?
          user.accepts_email_marketing = to_boolean(attributes['accepts_email_marketing']) if attributes['accepts_email_marketing'].present?
          user.tag_list = attributes['tags'] if attributes['tags'].present?

          if user.new_record?
            # Records that no shopper set this account up, for saved-card linking.
            user.import_id = import.id if user.has_attribute?(:import_id)
            password = SecureRandom.hex(16)
            user.password = password
            user.password_confirmation = password
          end
        end

        def assign_address(user)
          # Save user first so the address can point at it through the polymorphic owner.
          user.save! if user.new_record?

          address = user.bill_address || user.addresses.build
          address.first_name = attributes['first_name'].presence || user.first_name
          address.last_name = attributes['last_name'].presence || user.last_name
          address.company = attributes['company'].strip if attributes['company'].present?
          address.address1 = attributes['address1'].strip if attributes['address1'].present?
          address.address2 = attributes['address2'].strip if attributes['address2'].present?
          address.city = attributes['city'].strip if attributes['city'].present?
          address.postal_code = attributes['zip'].strip if attributes['zip'].present?
          address.phone = attributes['phone'].presence || user.phone

          if attributes['country_code'].present?
            address.country_code = attributes['country_code'].strip
          end

          if attributes['province_code'].present? && address.country_code.present?
            address.state_code = attributes['province_code'].strip
          end

          address.save!
          user.bill_address = address
          user.ship_address ||= address
        end

        def address_fields_present?
          %w[address1 city country_code].any? { |f| attributes[f].present? }
        end

        def to_boolean(value)
          value.to_s.strip.downcase.in?(%w[true yes 1 y])
        end
      end
    end
  end
end
