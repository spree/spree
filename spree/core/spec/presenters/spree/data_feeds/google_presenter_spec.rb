require 'spec_helper'

RSpec.describe Spree::DataFeeds::GooglePresenter do
  use_record_fixtures

  let(:store) { @default_store }
  let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }
  let(:product) { spree_products(:mug).tap { |product| product.update_columns(available_on: Date.current) } }
  let!(:variant) { spree_variants(:large_mug).tap { |variant| add_image(variant) } }
  let!(:delivery_method) do
    Spree::DeliveryMethod.create!(
      name: 'UPS Ground 1',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
      store: store
    )
  end

  before { Spree::StockLevel.where(variant_id: Spree::Variant.where(product_id: product.id).select(:id)).update_all(count_on_hand: 10, backorderable: false) }
  let(:origin) { 'https://shop.example.com' }
  let(:market) { store.default_market }
  let(:locale) { market.default_locale }
  let(:link_prefix) { "#{origin}/#{market.default_country.iso.downcase}/#{locale}" }

  subject(:presenter) { build_presenter }

  def build_presenter
    described_class.new(data_feed, channel: store.default_channel, market: market, locale: locale, origin: origin)
  end

  def generate(feed_presenter = presenter)
    Spree::Current.set(store: store, channel: store.default_channel, market: market, currency: market.currency, locale: locale) do
      I18n.with_locale(locale) { feed_presenter.call }
    end
  end

  def add_image(variant)
    Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
  end

  def create_variant(**attributes)
    Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, **attributes).tap { |variant| add_image(variant) }
  end

  def items_by_id(feed_xml)
    namespaces = { 'g' => 'http://base.google.com/ns/1.0' }
    Nokogiri::XML(feed_xml).xpath('//item').to_h do |item|
      [item.at_xpath('g:id', namespaces).text.to_i, item.elements.to_h { |element| [element.name, element.text] }]
    end
  end

  describe '#call' do
    let(:xml) { generate }

    context 'store information' do
      it 'includes store name' do
        expect(xml).to include("<title>#{store.name}</title>")
      end

      it 'includes store url' do
        expect(xml).to include("<link>#{origin}</link>")
      end

      it 'includes store description' do
        expect(xml).to include("<description>#{store.meta_description}</description>")
      end
    end

    it "leaves out a product the file's market excludes" do
      product.update!(market_availability: 'all_except', market_ids: [store.default_market.prefixed_id])

      expect(xml).not_to include("<g:item_group_id>#{product.id}</g:item_group_id>")
    end

    context 'required attributes' do
      it 'includes variant id' do
        expect(xml).to include("<g:id>#{variant.id}</g:id>")
      end

      it 'includes product id as item_group_id' do
        expect(xml).to include("<g:item_group_id>#{product.id}</g:item_group_id>")
      end

      it 'includes title with variant option values' do
        expect(xml).to include("<g:title>#{product.name} - #{variant.option_values.first.name}</g:title>")
      end

      it 'includes description' do
        expect(xml).to include("<g:description>#{Spree::RichTextHelper.to_plain_text(product.description)}</g:description>")
      end

      it 'strips markup from the description, since Google expects plain text' do
        product.update!(description: '<p>Soft cotton.</p><p>Machine <strong>washable</strong>.</p>')

        expect(xml).to include('<g:description>Soft cotton.
Machine washable.</g:description>')
      end

      it "links to the product with the file's country and language" do
        expect(xml).to include("<g:link>#{link_prefix}/products/#{product.slug}</g:link>")
      end

      it 'includes image link' do
        image = variant.images.first
        expected_url = Rails.application.routes.url_helpers.cdn_image_url(image.attachment.variant(:xlarge))
        expect(xml).to include("<g:image_link>#{expected_url}</g:image_link>")
      end

      it 'includes price' do
        expect(xml).to include("<g:price>#{variant.amount_in(store.default_currency)} #{store.default_currency}</g:price>")
      end

      # The variant's own cost_currency is unrelated to the currency the feed
      # quotes in, and may carry no price at all.
      context "when the variant's cost_currency differs from the store currency" do
        before { variant.update!(cost_currency: 'JPY') }

        it 'quotes the price in the store currency' do
          expect(xml).to include("<g:price>#{variant.amount_in(store.default_currency)} #{store.default_currency}</g:price>")
        end

        it 'emits no empty price' do
          expect(xml).not_to include('<g:price> ')
          expect(xml).not_to include('<g:price>JPY</g:price>')
        end
      end
    end

    context 'availability' do
      it 'shows in stock for available products' do
        expect(xml).to include('<g:availability>in stock</g:availability>')
      end

      it 'includes availability date' do
        expect(xml).to include("<g:availability_date>#{product.available_on.xmlschema}</g:availability_date>")
      end

      context 'when the variant has no stock but takes backorders' do
        before do
          variant.stock_levels.update_all(count_on_hand: 0, backorderable: true)
        end

        it 'shows out of stock, since Google requires a ship date with a backorder' do
          expect(xml).to include('<g:availability>out of stock</g:availability>')
        end
      end

      context 'when the variant has no stock' do
        before { variant.stock_levels.update_all(count_on_hand: 0, backorderable: false) }

        it 'shows out of stock' do
          expect(xml).to include('<g:availability>out of stock</g:availability>')
        end
      end

      # Stock counts only where the market can be shipped from.
      context 'when no delivery method ships to the market' do
        before { Spree::DeliveryMethod.update_all(deleted_at: Time.current) }

        it 'shows out of stock' do
          expect(xml).to include('<g:availability>out of stock</g:availability>')
        end
      end

      context 'when the only delivery method ships to another country' do
        let(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 1', store: store) }
        before do
          Spree::DeliveryMethod.update_all(deleted_at: Time.current)
          zone.members.create!(member_type: 'country', country_code: 'JP')
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 2',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: store,
            delivery_zone: zone
          )
        end

        it 'shows out of stock' do
          expect(xml).to include('<g:availability>out of stock</g:availability>')
        end
      end

      context 'when the only delivery method to the market is in another delivery profile' do
        before do
          Spree::DeliveryMethod.update_all(deleted_at: Time.current)
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 1',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: store,
            delivery_profile: Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 1', store: store)
          )
        end

        it 'shows out of stock' do
          expect(xml).to include('<g:availability>out of stock</g:availability>')
        end
      end

      context 'when the variant has its own delivery profile, which no method ships' do
        before do
          variant.update!(delivery_profile: Spree::DeliveryProfiles::Shipping.create!(
            name: 'Delivery Profile 2',
            store: store
          ))
        end

        it 'shows out of stock' do
          expect(items_by_id(xml)[variant.id]['availability']).to eq('out of stock')
        end
      end

      context 'when nothing ships to the market and the variant needs no stock' do
        before { Spree::DeliveryMethod.update_all(deleted_at: Time.current) }

        it 'shows out of stock for a variant that is not tracked' do
          variant.update!(track_inventory: false)

          expect(items_by_id(xml)[variant.id]['availability']).to eq('out of stock')
        end

        it 'shows out of stock for a pre-order' do
          variant.update!(preorderable: true, preorder_ships_at: 1.month.from_now)

          expect(items_by_id(xml)[variant.id]['availability']).to eq('out of stock')
        end
      end

      context 'when only a location without the variant ships to the market and the variant needs no stock' do
        it 'shows out of stock for a variant that is not tracked' do
          variant.update!(track_inventory: false)
          variant.stock_levels.delete_all

          expect(items_by_id(xml)[variant.id]['availability']).to eq('out of stock')
        end

        it 'shows out of stock for a pre-order' do
          variant.update!(preorderable: true, preorder_ships_at: 1.month.from_now)
          variant.stock_levels.delete_all

          expect(items_by_id(xml)[variant.id]['availability']).to eq('out of stock')
        end
      end

      context "when the variant's seller is suspended" do
        let(:seller) { spree_sellers(:northwind) }

        before { variant.update!(seller: seller) }

        it 'shows out of stock' do
          expect(items_by_id(generate(build_presenter))[variant.id]['availability']).to eq('in stock')

          seller.update!(status: 'suspended')

          expect(items_by_id(generate(build_presenter))[variant.id]['availability']).to eq('out of stock')
        end
      end

      context 'when the variant is a pre-order with stock on hand' do
        before { variant.update!(preorderable: true, preorder_ships_at: 1.month.from_now) }

        it 'shows preorder, available when it ships' do
          expect(xml).to include('<g:availability>preorder</g:availability>')
          expect(xml).to include("<g:availability_date>#{variant.preorder_ships_at.xmlschema}</g:availability_date>")
        end
      end

      context 'when the variant is a pre-order with no ship date' do
        before { variant.update!(preorderable: true, preorder_ships_at: nil) }

        it 'shows out of stock once launched, since Google requires a date with a pre-order' do
          expect(items_by_id(xml)[variant.id]['availability']).to eq('out of stock')
        end

        it 'shows preorder until the launch, available when it launches' do
          launch = 1.month.from_now.beginning_of_minute
          product.product_publications.update_all(published_at: launch)

          item = items_by_id(xml)[variant.id]
          expect(item['availability']).to eq('preorder')
          expect(item['availability_date']).to eq(launch.xmlschema)
        end
      end

      context 'when availability date is nil' do
        let(:product) { spree_products(:mug) }

        it 'shows in stock' do
          expect(xml).to include('<g:availability>in stock</g:availability>')
        end

        it 'does not include availability date' do
          expect(xml).not_to include('<g:availability_date>')
        end
      end
    end

    context 'product with only default variant' do
      let(:product) { spree_products(:shirt) }
      let!(:variant) { nil }

      before do
        product.default_variant.images << Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
      end

      it 'includes default variant in feed' do
        expect(xml).to include("<g:id>#{product.default_variant.id}</g:id>")
      end

      it 'includes product name as title' do
        expect(xml).to include("<g:title>#{product.name}</g:title>")
      end
    end

    context 'optional attributes from product custom_fields' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          label: 'Brand',
          key: 'brand'
        )
      end
      let!(:custom_field) do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: product,
          custom_field_definition: custom_field_definition,
          value: 'Nike'
        )
      end

      it 'includes product custom_fields' do
        expect(xml).to include("<g:brand>#{product.custom_fields.first.value}</g:brand>")
      end
    end

    context 'custom_field with a price' do
      def set_price_field(key, value)
        definition = Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          store: store,
          label: key,
          key: key
        )
        Spree::CustomFields::ShortText.create!(resource: product, custom_field_definition: definition, value: value)
      end

      it "sends one in the file's currency" do
        set_price_field('sale_price', "9.99 #{market.currency}")
        set_price_field('shipping', "US::2 Day:4.99 #{market.currency}")

        expect(xml).to include("<g:sale_price>9.99 #{market.currency}</g:sale_price>")
        expect(xml).to include("<g:shipping>US::2 Day:4.99 #{market.currency}</g:shipping>")
      end

      it 'sends one that names no currency' do
        set_price_field('shipping', 'US::2 Day:4.99')

        expect(xml).to include('<g:shipping>US::2 Day:4.99</g:shipping>')
      end

      it 'leaves out one in another currency' do
        set_price_field('sale_price', '9.99 JPY')
        set_price_field('shipping', 'JP::Standard:500 JPY')

        expect(xml).not_to include('<g:sale_price>')
        expect(xml).not_to include('<g:shipping>')
      end
    end

    context 'custom_field with a key that is not a known Google attribute' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          label: 'Internal',
          key: 'internal_note'
        )
      end
      let!(:custom_field) do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: product,
          custom_field_definition: custom_field_definition,
          value: 'secret'
        )
      end

      it 'omits the custom_field from the feed' do
        expect(xml).not_to include('internal_note')
        expect(xml).not_to include('secret')
      end
    end

    context 'custom_field whose key collides with a Ruby method name' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          label: 'System',
          key: 'brand'
        ).tap do |definition|
          definition.update_column(:key, 'system')
        end
      end
      let!(:custom_field) do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: product,
          custom_field_definition: custom_field_definition,
          value: 'id'
        )
      end

      it 'does not dispatch the key as a method and omits it from the feed' do
        expect(xml).not_to include('<g:system>')
      end
    end

    context 'custom_field whose key matches a required attribute' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          label: 'Item Group',
          key: 'item_group_id'
        )
      end
      let!(:custom_field) do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: product,
          custom_field_definition: custom_field_definition,
          value: 'injected'
        )
      end

      it 'does not emit the custom_field value, only the required item_group_id' do
        expect(xml).to include("<g:item_group_id>#{product.id}</g:item_group_id>")
        expect(xml).not_to include('<g:item_group_id>injected</g:item_group_id>')
      end
    end

    describe 'gtin' do
      let(:product_gtin_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          label: 'GTIN',
          key: 'gtin'
        )
      end
      let(:variant_gtin_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          label: 'GTIN',
          key: 'gtin',
          resource_type: 'Spree::Variant'
        )
      end

      # The g:gtin values of each item, keyed by variant id.
      let(:gtins) do
        namespaces = { 'g' => 'http://base.google.com/ns/1.0' }
        Nokogiri::XML(xml).xpath('//item').to_h do |item|
          [item.at_xpath('g:id', namespaces).text.to_i, item.xpath('g:gtin', namespaces).map(&:text)]
        end
      end

      def set_gtin_field(record, definition, value)
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: record,
          custom_field_definition: definition,
          value: value
        )
      end

      it "sends the variant's barcode, without spaces or hyphens" do
        variant.update!(barcode: '0 36000-29145-2')

        expect(gtins[variant.id]).to eq(['036000291452'])
      end

      it 'prefers the barcode over both custom fields' do
        variant.update!(barcode: '036000291452')
        set_gtin_field(variant, variant_gtin_definition, '4006381333931')
        set_gtin_field(product, product_gtin_definition, '9780306406157')

        expect(gtins[variant.id]).to eq(['036000291452'])
      end

      it "falls back to the variant's gtin custom field" do
        set_gtin_field(variant, variant_gtin_definition, '4006381333931')

        expect(gtins[variant.id]).to eq(['4006381333931'])
      end

      it 'skips a barcode that is not a valid GTIN' do
        variant.update!(barcode: '036000291453')
        set_gtin_field(variant, variant_gtin_definition, '4006381333931')

        expect(gtins[variant.id]).to eq(['4006381333931'])
      end

      it 'sends nothing when no source holds a valid GTIN' do
        variant.update!(barcode: 'SKU-1234')
        set_gtin_field(variant, variant_gtin_definition, '4006381333932')

        expect(gtins[variant.id]).to eq([])
      end

      it 'ignores a gtin custom field hidden from the storefront' do
        set_gtin_field(variant, Spree::CustomFieldDefinition.create!(
                                  namespace: 'custom',
                                  label: 'Custom Field',
                                  field_type: 'Spree::CustomFields::ShortText',
                                  storefront_visible: false,
                                  key: 'gtin',
                                  resource_type: 'Spree::Variant'
                                ), '4006381333931')

        expect(gtins[variant.id]).to eq([])
      end

      it 'sends each variant its own barcode' do
        other_variant = create_variant(barcode: '73513537')
        variant.update!(barcode: '036000291452')

        expect(gtins[variant.id]).to eq(['036000291452'])
        expect(gtins[other_variant.id]).to eq(['73513537'])
      end

      it "does not copy the product's gtin custom field onto a product with several variants" do
        create_variant
        set_gtin_field(product, product_gtin_definition, '4006381333931')

        expect(gtins.size).to be >= 2
        expect(gtins.values).to all(eq([]))
      end

      it 'keeps brand and mpn from the product custom fields' do
        set_gtin_field(product, Spree::CustomFieldDefinition.create!(
                                  namespace: 'custom',
                                  field_type: 'Spree::CustomFields::ShortText',
                                  resource_type: 'Spree::Product',
                                  storefront_visible: true,
                                  label: 'Brand',
                                  key: 'brand'
                                ), 'Nike')
        set_gtin_field(product, Spree::CustomFieldDefinition.create!(
                                  namespace: 'custom',
                                  field_type: 'Spree::CustomFields::ShortText',
                                  resource_type: 'Spree::Product',
                                  storefront_visible: true,
                                  label: 'MPN',
                                  key: 'mpn'
                                ), 'NK-100')
        variant.update!(barcode: '036000291452')

        expect(xml).to include('<g:brand>Nike</g:brand>')
        expect(xml).to include('<g:mpn>NK-100</g:mpn>')
      end

      context 'when the product has a single variant' do
        let(:product) { spree_products(:shirt) }
        let!(:variant) { nil }
        let(:default_variant) { product.default_variant }

        before { default_variant.images << Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg')) }

        it "sends the product's gtin custom field" do
          set_gtin_field(product, product_gtin_definition, '4006381333931')

          expect(gtins[default_variant.id]).to eq(['4006381333931'])
        end

        it "skips the product's gtin custom field when it is not a valid GTIN" do
          set_gtin_field(product, product_gtin_definition, '4006381333932')

          expect(gtins[default_variant.id]).to eq([])
        end

        it 'sends one g:gtin, from the barcode, when the product field holds another' do
          default_variant.update!(barcode: '036000291452')
          set_gtin_field(product, product_gtin_definition, '4006381333931')

          expect(gtins[default_variant.id]).to eq(['036000291452'])
        end
      end

      it 'reads custom fields and option values without a query per product' do
        count_queries = lambda do
          queries = 0
          counter = lambda do |*, payload|
            queries += 1 if payload[:sql].match?(/FROM "?(spree_custom_fields|spree_custom_field_definitions|spree_option_values)"?/)
          end
          ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { generate(build_presenter) }
          queries
        end
        add_product = lambda do
          other_product = Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }]
          )
          other_variant = create_variant(product: other_product)
          set_gtin_field(other_variant, variant_gtin_definition, '4006381333931')
        end

        add_product.call
        queries_for_two_products = count_queries.call
        2.times { add_product.call }

        expect(count_queries.call).to eq(queries_for_two_products)
      end
    end

    context 'title generation does not mutate product name' do
      it 'generates independent titles for multiple variants' do
        option_type = Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1')
        option_a = Spree::OptionValue.create!(label: 'Option Value 1', name: 'option-a', option_type: option_type)
        option_b = Spree::OptionValue.create!(label: 'Option Value 2', name: 'option-b', option_type: option_type)

        create_variant(option_values: [option_a])
        create_variant(option_values: [option_b])

        expect(xml).to include("#{product.name} - option-a</g:title>")
        expect(xml).to include("#{product.name} - option-b</g:title>")
        expect(xml).not_to include('option-a - option-b')
      end
    end
  end

  describe '#item_count' do
    it 'counts the items the last call wrote' do
      feed_xml = generate

      expect(presenter.item_count).to eq(items_by_id(feed_xml).size).and be_positive
    end
  end

  # Google takes one currency and one language per file.
  context 'in another market and language' do
    let(:market) do
      Spree::Market.create!(
        store: store,
        name: 'Europe',
        currency: 'EUR',
        countries: [Spree::Country.by_iso('DE')],
        default_locale: 'de',
        supported_locales: %w[de fr]
      )
    end
    let(:locale) { 'fr' }
    let(:xml) { generate }

    before do
      variant.prices.create!(currency: 'EUR', amount: BigDecimal('21.5'))
      Mobility.with_locale(:fr) { product.update!(name: 'Chemise') }
    end

    it "prices items in the market's currency" do
      expect(items_by_id(xml)[variant.id]['price']).to eq('21.5 EUR')
    end

    it "links with the market's country and the file's language" do
      expect(items_by_id(xml)[variant.id]['link']).to eq("#{origin}/de/fr/products/#{product.slug}")
    end

    it "names products in the file's language" do
      expect(items_by_id(xml)[variant.id]['title']).to start_with('Chemise')
    end

    it 'leaves out a variant with no price in that currency' do
      variant.prices.where(currency: 'EUR').delete_all

      expect(items_by_id(xml)).not_to have_key(variant.id)
    end
  end

  context 'with a price list that applies to every guest' do
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', store: store, status: 'active') }
    let(:xml) { generate }

    before do
      Spree::Price.create!(
        variant: variant,
        price_list: price_list,
        currency: market.currency,
        amount: BigDecimal('3.33')
      )
    end

    it 'quotes the price a guest pays' do
      expect(items_by_id(xml)[variant.id]['price']).to eq("3.33 #{market.currency}")
    end
  end
end
