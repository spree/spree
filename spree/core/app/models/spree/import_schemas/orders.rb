module Spree
  module ImportSchemas
    # One row per line item; rows sharing a number are one historical order.
    # Order-level values may be given on the first row only.
    class Orders < Spree::ImportSchema
      ADDRESS_FIELDS = [
        ['name', 'name'], ['first_name', 'first name'], ['last_name', 'last name'], ['company', 'company'],
        ['address1', 'address 1'], ['address2', 'address 2'], ['city', 'city'], ['zip', 'zip'],
        ['province_code', 'province code'], ['country_code', 'country code'], ['phone', 'phone']
      ].freeze
      TAX_COLUMNS = 5

      FIELDS = [
        { name: 'number', label: 'Number', required: true },
        { name: 'placed_at', label: 'Placed at', required: true },
        { name: 'item_name', label: 'Item name', required: true },
        { name: 'item_quantity', label: 'Item quantity', required: true },
        { name: 'item_price', label: 'Item price', required: true },
        { name: 'source_id', label: 'Source ID' },
        { name: 'email', label: 'Email' },
        { name: 'currency', label: 'Currency' },
        { name: 'status', label: 'Status' },
        { name: 'payment_status', label: 'Payment status' },
        { name: 'fulfillment_status', label: 'Fulfillment status' },
        { name: 'canceled_at', label: 'Canceled at' },
        { name: 'note', label: 'Note' },
        { name: 'tags', label: 'Tags' },
        { name: 'channel', label: 'Channel' },
        { name: 'market', label: 'Market' },
        { name: 'item_sku', label: 'Item SKU' },
        { name: 'item_discount', label: 'Item discount' },
        { name: 'item_taxable', label: 'Item taxable' },
        { name: 'item_fulfillment_status', label: 'Item fulfillment status' },
        { name: 'shipping_total', label: 'Shipping total' },
        { name: 'shipping_method', label: 'Shipping method' },
        { name: 'discount_code', label: 'Discount code' },
        { name: 'discount_total', label: 'Discount total' },
        *(1..TAX_COLUMNS).flat_map do |index|
          [{ name: "tax_name_#{index}", label: "Tax #{index} name" },
           { name: "tax_amount_#{index}", label: "Tax #{index} amount" }]
        end,
        { name: 'tax_included', label: 'Tax included' },
        { name: 'total', label: 'Total' },
        { name: 'paid_total', label: 'Paid total' },
        { name: 'refunded_total', label: 'Refunded total' },
        { name: 'payment_gateway', label: 'Payment gateway' },
        { name: 'payment_reference', label: 'Payment reference' },
        *%w[billing shipping].flat_map do |kind|
          ADDRESS_FIELDS.map { |field, label| { name: "#{kind}_#{field}", label: "#{kind.capitalize} #{label}" } }
        end
      ].freeze
    end
  end
end
