module Spree
  module DataFeeds
    # Writes OpenAI's product feed format, one JSON object per line and one
    # line per variant
    # (https://developers.openai.com/commerce/specs/file-upload/products).
    class OpenAiPresenter < BasePresenter
      MAX_TITLE_LENGTH = 150
      MAX_DESCRIPTION_LENGTH = 5000

      AVAILABILITY = { in_stock: 'in_stock', preorder: 'pre_order', backorder: 'backorder', out_of_stock: 'out_of_stock' }.freeze

      # Optional fields sent from the product's custom fields of the same key.
      TEXT_ATTRIBUTES = %w[mpn color size material].freeze

      # The same, for fields that take only these values.
      ENUM_ATTRIBUTES = {
        'condition' => %w[new refurbished used],
        'gender' => %w[male female unisex],
        'age_group' => %w[newborn infant toddler kids adult]
      }.freeze

      # @return [String] JSONL feed for ChatGPT
      def call
        @item_count = 0
        lines = +''
        each_variant do |product, variant, single_variant|
          item = build_item(product, variant, single_variant: single_variant)
          next if item.nil?

          lines << JSON.generate(item) << "\n"
          @item_count += 1
        end
        lines
      end

      private

      # @return [Hash, nil] nil for a variant without an image or a price,
      #   both of which OpenAI requires
      def build_item(product, variant, single_variant:)
        image_url = image_link(variant, product)
        prices = price_attributes(variant)
        return if image_url.nil? || prices.nil?

        options = option_labels(variant)
        title = [product.name, *options.values].join(' - ')
        own_values = option_values_by_key(variant)
        custom_values = custom_field_values(product).except(*own_values.keys)

        {
          item_id: variant.prefixed_id,
          title: title.truncate(MAX_TITLE_LENGTH),
          description: (plain_description(product).presence || title).truncate(MAX_DESCRIPTION_LENGTH),
          url: item_url(product, variant, single_variant: single_variant),
          brand: own_values['brand'] || custom_values['brand'],
          seller_name: variant.resolved_seller&.name || store.name,
          image_url: image_url,
          availability: AVAILABILITY.fetch(availability_for(product, variant)),
          **prices,
          target_countries: market.country_codes,
          is_eligible_search: true,
          # The buyer finishes on the store's own checkout.
          is_eligible_checkout: false,
          gtin: gtin_for(product, variant, single_variant: single_variant),
          **(single_variant ? {} : { group_id: product.prefixed_id, listing_has_variations: true, variant_dict: options }),
          **optional_attributes(custom_values)
        }.compact
      end

      # The variant's own address, so the page opens on the listed price.
      def item_url(product, variant, single_variant:)
        url = product_url(product)
        single_variant ? url : "#{url}?#{{ variant: variant.prefixed_id }.to_query}"
      end

      # OpenAI wants the regular price in `price` and what the buyer pays
      # now, when it is less, in `sale_price`. Neither may be zero.
      #
      # @return [Hash, nil]
      def price_attributes(variant)
        price = price_for(variant)
        amount, regular_amount = [price&.amount, price&.compare_at_amount].map do |value|
          Spree::Money::Rounding.to_currency(value || 0, currency)
        end
        return unless amount.positive?
        return { price: format_amount(amount) } unless regular_amount > amount

        { price: format_amount(regular_amount), sale_price: format_amount(amount) }
      end

      def format_amount(amount)
        "#{Spree::Money::Rounding.format(amount, currency)} #{currency}"
      end

      # @return [Hash{String => String}] such as `{ "Color" => "Black" }`
      def option_labels(variant)
        variant.option_values.sort_by { |value| value.option_type.position }.
          to_h { |value| [value.option_type.label, value.label] }.compact_blank
      end

      # OpenAI wants these fields to agree with `variant_dict`, and a product's
      # custom field holds one value for all of its variants, so the variant's
      # own option replaces it.
      #
      # @return [Hash{String => String}] such as `{ "color" => "Black" }`
      def option_values_by_key(variant)
        variant.option_values.to_h { |value| [value.option_type.name.parameterize.underscore, value.label] }
      end

      def custom_field_values(product)
        product.storefront_custom_fields.to_h { |custom_field| [attribute_key(custom_field), custom_field.text_value.to_s.strip.presence] }
      end

      def optional_attributes(values)
        enums = ENUM_ATTRIBUTES.to_h { |key, allowed| [key, values[key]&.downcase.then { |value| value if allowed.include?(value) }] }
        values.slice(*TEXT_ATTRIBUTES).merge(enums).symbolize_keys
      end
    end
  end
end
