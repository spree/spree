require 'nokogiri'

module Spree
  module DataFeeds
    class GooglePresenter < BasePresenter
      # Optional Google Merchant Center product attributes sourced from
      # custom_fields. See https://support.google.com/merchants/answer/7052112
      # `gtin` is not among them: it is resolved per variant, see #gtin_for.
      OPTIONAL_ATTRIBUTES = %w[
        brand mpn identifier_exists condition adult multipack is_bundle
        age_group color gender material pattern size size_type size_system
        product_length product_width product_height product_weight
        google_product_category product_type sale_price sale_price_effective_date
        cost_of_goods_sold unit_pricing_measure unit_pricing_base_measure
        shipping shipping_label shipping_weight shipping_length shipping_width
        shipping_height ships_from_country transit_time_label max_handling_time
        min_handling_time tax tax_category energy_efficiency_class
        min_energy_efficiency_class max_energy_efficiency_class
        gtin_source expiration_date custom_label_0 custom_label_1 custom_label_2
        custom_label_3 custom_label_4 mobile_link additional_image_link
      ].freeze

      # Optional attributes whose value names an amount with its currency.
      PRICED_ATTRIBUTES = %w[sale_price shipping].freeze

      # @return [String] RSS XML feed for Google Merchant Center
      def call
        @item_count = 0
        builder = Nokogiri::XML::Builder.new(encoding: 'UTF-8') do |xml|
          xml.rss('xmlns:g' => 'http://base.google.com/ns/1.0', 'version' => '2.0') do
            xml.channel do
              build_store_info(xml)
              build_items(xml)
            end
          end
        end

        builder.to_xml
      end

      private

      def build_store_info(xml)
        xml.title store.name
        xml.link origin
        xml.description store.meta_description
      end

      def build_items(xml)
        products.includes(
          :primary_media, :seller,
          storefront_custom_fields: :custom_field_definition,
          variants: [
            :primary_media, :prices, :seller,
            { storefront_custom_fields: :custom_field_definition },
            { option_values: :option_type },
            { stock_levels: [:stock_location, :active_stock_reservations] }
          ]
        ).preload(:product_publications).find_each do |product|
          # Select from the preloaded variants, so their custom fields, media
          # and option values come without a query per variant.
          active_ids = product.variants.active(currency).reorder(nil).ids
          feed_variants = product.variants.select { |variant| active_ids.include?(variant.id) }

          feed_variants.each do |variant|
            build_item(xml, product, variant, single_variant: feed_variants.one?)
          end
        end
      end

      def build_item(xml, product, variant, single_variant:)
        image_url = image_link(variant, product)
        return if image_url.nil?

        amount = price_for(variant)&.amount
        return if amount.nil?

        xml.item do
          build_required_attributes(xml, product, variant, image_url, amount)
          build_optional_attributes(xml, product)
          gtin = gtin_for(product, variant, single_variant: single_variant)
          append_g_element(xml, 'gtin', gtin) if gtin
        end
        @item_count += 1
      end

      # `g:id` and `g:item_group_id` stay the raw ids the feed has written
      # since 5.4, an exception to the prefixed id rule: Merchant Center
      # treats a changed id as a new product and drops its history.
      def build_required_attributes(xml, product, variant, image_url, amount)
        xml['g'].id variant.id
        xml['g'].item_group_id product.id
        xml['g'].title format_title(product, variant)
        xml['g'].description plain_description(product).presence || format_title(product, variant)
        xml['g'].link product_url(product)
        xml['g'].image_link image_url
        xml['g'].price "#{amount} #{currency}"
        availability_status = availability(product, variant)
        xml['g'].availability availability_status
        available_from = availability_status == 'preorder' ? preorder_date(product, variant) : product.available_on
        xml['g'].availability_date available_from.xmlschema if available_from.present?
      end

      def build_optional_attributes(xml, product)
        product.storefront_custom_fields.each do |custom_field|
          key = attribute_key(custom_field)
          next unless OPTIONAL_ATTRIBUTES.include?(key)
          next if PRICED_ATTRIBUTES.include?(key) && in_another_currency?(custom_field.text_value)

          append_g_element(xml, key, custom_field.text_value)
        end
      end

      # A custom field holds one value for every market, but a file holds one
      # currency: Google rejects an item whose sale price is in another.
      def in_another_currency?(value)
        # A shipping value may name a service such as "2 Day" before the amount.
        named_currency = value.to_s.scan(/\d\s*([a-z]{3})\b/i).flatten.reverse.find { |code| ::Money::Currency.find(code) }
        named_currency.present? && !named_currency.casecmp?(currency)
      end

      # Google wants one GTIN per variant, never shared between variants. The
      # variant's barcode comes first, then its own `gtin` custom field. The
      # product's `gtin` field is used only when the product has one variant
      # in the feed, since it cannot tell several variants apart. A value
      # that is not a valid GTIN is skipped rather than sent.
      def gtin_for(product, variant, single_variant:)
        candidates = [variant.barcode, gtin_custom_field_value(variant)]
        candidates << gtin_custom_field_value(product) if single_variant

        candidates.filter_map { |value| Spree::Gtin.normalize(value) }.first
      end

      def gtin_custom_field_value(record)
        record.storefront_custom_fields.find { |custom_field| attribute_key(custom_field) == 'gtin' }&.text_value
      end

      def attribute_key(custom_field)
        custom_field.custom_field_definition.key.parameterize.underscore
      end

      def append_g_element(xml, name, value)
        parent = xml.parent
        node = Nokogiri::XML::Node.new(name, parent.document)
        node.namespace = parent.namespace_scopes.find { |ns| ns.prefix == 'g' }
        node.content = value
        parent << node
      end

      # Google expects plain text in g:description, not markup. Memoized per
      # product: this is called once per variant, and stripping the markup
      # parses the whole description each time.
      def plain_description(product)
        @plain_descriptions ||= {}
        @plain_descriptions[product.id] ||= Spree::RichTextHelper.to_plain_text(product.description)
      end

      def format_title(product, variant)
        parts = [product.name]
        variant.option_values.each do |option_value|
          parts << option_value.name
        end
        parts.join(' - ')
      end

      def image_link(variant, product)
        image = variant.primary_media || product.primary_media
        return if image.nil?

        Rails.application.routes.url_helpers.cdn_image_url(image.attachment.variant(:xlarge))
      end

      def availability(product, variant)
        return 'out of stock' unless sold_in_market?(variant, product)

        quantifier = quantifier_for(variant, product)
        return 'out of stock' unless quantifier.can_supply?
        # A pre-order ships later, even with stock on hand. Google requires a
        # date with it, as it does with 'backorder' below.
        return preorder_date(product, variant) ? 'preorder' : 'out of stock' if variant.preorder?
        return 'out of stock' unless launched?(product)

        # Google wants a ship date with 'backorder', and Spree has none to give.
        quantifier.total_on_hand.positive? ? 'in stock' : 'out of stock'
      end

      # When the pre-order ships or, with no ship date, when its product launches.
      def preorder_date(product, variant)
        variant.preorder_ships_at || (product.available_on if product.available_on&.future?)
      end
    end
  end
end
