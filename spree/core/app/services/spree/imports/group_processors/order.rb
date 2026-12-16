module Spree
  module Imports
    module GroupProcessors
      # Turns the rows of one order into what Spree::Orders::ImportHistorical
      # takes, and writes the order through it.
      #
      # Order-level values are read from the first row that has them: some
      # exports write them on an order's first row only.
      class Order
        TRUE_VALUES = %w[true yes y 1].freeze
        FALSE_VALUES = %w[false no n 0].freeze

        # @param import [Spree::Imports::Orders]
        # @param rows [Array<Spree::ImportRow>]
        def initialize(import, rows, mappings:, schema_fields:)
          @import = import
          @attributes = rows.map do |row|
            import.row_processor_class.new(row, mappings: mappings, schema_fields: schema_fields).attributes
          end
        end

        attr_reader :import, :attributes

        # @return [Spree::Order]
        def process!
          result = Spree::Orders::ImportHistorical.call(
            store: import.store,
            import: import,
            order: order_values,
            lines: attributes.map { |row| line_values(row) },
            reference_system: import.reference_system,
            payment_method: import.payment_method_for(value_of('payment_gateway')),
            channel: import.default_channel,
            market: import.default_market
          )
          raise ArgumentError, result.error.to_s if result.failure?

          result.value[:order]
        end

        private

        def order_values
          {
            number: value_of('number'),
            source_id: value_of('source_id'),
            placed_at: time('placed_at'),
            email: value_of('email'),
            currency: value_of('currency'),
            payment_status: value_of('payment_status'),
            fulfillment_status: value_of('fulfillment_status'),
            canceled_at: canceled_at,
            note: value_of('note'),
            tags: value_of('tags'),
            channel: value_of('channel'),
            market: value_of('market'),
            shipping_total: decimal('shipping_total'),
            shipping_method: value_of('shipping_method'),
            discount_code: value_of('discount_code'),
            discount_total: decimal('discount_total'),
            taxes: taxes,
            tax_included: boolean(value_of('tax_included')),
            total: decimal('total'),
            paid_total: decimal('paid_total'),
            refunded_total: decimal('refunded_total'),
            payment_reference: value_of('payment_reference'),
            bill_address: address('billing'),
            ship_address: address('shipping')
          }
        end

        def line_values(row)
          {
            sku: row['item_sku'],
            name: row['item_name'],
            # A preset may split a combined line name into these two.
            product_name: row['item_product_name'],
            variant_title: row['item_variant_title'],
            quantity: row['item_quantity'].to_s.strip.then { |value| value.match?(/\A\d+\z/) ? value.to_i : value },
            price: parse_decimal(row['item_price'], 'item_price') || BigDecimal('0'),
            discount: parse_decimal(row['item_discount'], 'item_discount'),
            taxable: boolean(row['item_taxable']),
            fulfillment_status: row['item_fulfillment_status']
          }
        end

        # A canceled status with no date is canceled when it was placed.
        def canceled_at
          time('canceled_at') || (time('placed_at') if %w[canceled cancelled].include?(value_of('status').to_s.strip.downcase))
        end

        def taxes
          (1..Spree::ImportSchemas::Orders::TAX_COLUMNS).filter_map do |index|
            amount = decimal("tax_amount_#{index}")
            { name: value_of("tax_name_#{index}"), amount: amount } if amount
          end
        end

        def address(kind)
          Spree::ImportSchemas::Orders::ADDRESS_FIELDS.to_h do |field, _|
            key = { 'zip' => :postal_code, 'province_code' => :state_code }.fetch(field, field.to_sym)
            [key, value_of("#{kind}_#{field}")]
          end
        end

        def value_of(field)
          attributes.each do |row|
            value = row[field]
            return value.to_s.strip if value.present?
          end
          nil
        end

        def decimal(field)
          parse_decimal(value_of(field), field)
        end

        def parse_decimal(value, field)
          Spree::Money::Rounding.parse_decimal(value)
        rescue Spree::Money::InvalidFormat
          raise ArgumentError, I18n.t('spree.import_invalid_number', column: field, value: value.to_s.strip)
        end

        def time(field)
          value = value_of(field)
          return if value.blank?

          # A time without an offset is the store's local time.
          store_zone.parse(value) || raise(ArgumentError)
        rescue ArgumentError
          raise ArgumentError, I18n.t('spree.import_orders.invalid_time', column: field, value: value)
        end

        def store_zone
          @store_zone ||= Time.find_zone(import.store.preferred_timezone) || Time.zone
        end

        def boolean(value)
          text = value.to_s.strip.downcase
          return true if TRUE_VALUES.include?(text)

          false if FALSE_VALUES.include?(text)
        end
      end
    end
  end
end
