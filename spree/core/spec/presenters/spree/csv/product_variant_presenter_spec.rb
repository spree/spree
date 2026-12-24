require 'spec_helper'

RSpec.describe Spree::CSV::ProductVariantPresenter do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) do
    Spree::Product.create!(
      name: 'Product 1',
      sku: 'PRODUCT-1',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      width: 10,
      height: 15,
      depth: 20,
      dimensions_unit: 'in',
      weight_unit: 'lb',
      product_publications: [Spree::ProductPublication.new(channel: store.default_channel)]
    )
  end
  let(:variant) { product.default_variant }
  let(:properties) { [] }
  let(:taxons) { [] }
  let(:custom_fields) { [] }
  let(:presenter) { described_class.new(product, variant, 0, properties, taxons, store, custom_fields) }
  let(:default_publication) { product.product_publications.find_by(channel: store.default_channel) }

  let!(:variant_images) { Array.new(3) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) } }

  describe '#call' do
    subject { presenter.call }

    it 'returns array with correct values' do
      expect(subject[0]).to eq product.id
      expect(subject[1]).to eq variant.sku
      expect(subject[2]).to eq product.name
      expect(subject[3]).to eq product.slug
      expect(subject[4]).to eq product.status
      expect(subject[5]).to be_nil # seller_name: the store's own product has no seller
      expect(subject[6]).to eq product.description&.html_safe
      expect(subject[7]).to eq product.meta_title
      expect(subject[8]).to eq product.meta_description
      expect(subject[9]).to eq product.meta_keywords
      expect(subject[10]).to eq product.tag_list.to_s
      expect(subject[11]).to eq product.label_list.to_s
      expect(subject[12]).to eq '19.99'
      expect(subject[13]).to eq '0.00'
      expect(subject[14]).to eq store.default_currency
      expect(subject[15]).to eq Spree::Money::Rounding.format_decimal(variant.width)
      expect(subject[16]).to eq Spree::Money::Rounding.format_decimal(variant.height)
      expect(subject[17]).to eq Spree::Money::Rounding.format_decimal(variant.depth)
      expect(subject[18]).to eq 'in'
      expect(subject[19]).to eq Spree::Money::Rounding.format_decimal(variant.weight)
      expect(subject[20]).to eq 'lb'
      expect(subject[21]).to eq default_publication.published_at&.strftime('%Y-%m-%d %H:%M:%S')
      expect(subject[22]).to eq(
        (variant.discontinue_on || default_publication.unpublished_at)&.strftime('%Y-%m-%d %H:%M:%S')
      )
      expect(subject[23]).to eq variant.track_inventory?
      default_level = variant.stock_levels.find_by(stock_location: store.default_stock_location)
      expect(subject[24]).to eq default_level&.count_on_hand
      expect(subject[25]).to eq default_level&.backorderable
      expect(subject[26]).to eq nil
      expect(subject[27]).to eq variant.tax_category&.name
      expect(subject[28]).to eq product.product_type&.name
      expect(subject[29]).to end_with(variant.images[0].filename.to_s)
      expect(subject[30]).to end_with(variant.images[1].filename.to_s)
      expect(subject[31]).to end_with(variant.images[2].filename.to_s)
      expect(subject[32]).to eq nil
      expect(subject[33]).to eq nil
      expect(subject[34]).to eq nil
      expect(subject[35]).to eq nil
      expect(subject[36]).to eq nil
      expect(subject[37]).to eq nil
    end

    context 'when units are promised to an order and held by a cart' do
      let(:stock_location) do
        Spree::StockLocation.create!(
          name: 'Location 1',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )
      end
      let(:presenter) { described_class.new(product, variant, 0, [], [], store, [], default_stock_location: stock_location) }
      let(:stock_level) { variant.stock_levels.find_by!(stock_location: stock_location) }
      let(:cart) { spree_carts(:empty) }

      before do
        stub_store_preferences(stock_reservations_enabled: true)
        variant.update!(track_inventory: true)
        variant.set_stock(12, false, stock_location)
        stock_level.update_columns(allocated_count: 3)
        Spree::StockReservation.create!(
          stock_level: stock_level,
          line_item: Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: variant),
          cart: cart,
          quantity: 1,
          expires_at: 10.minutes.from_now
        )
      end

      it 'exports the shelf count as inventory_count' do
        expect(variant.total_on_hand).to eq 8
        expect(subject[described_class::CSV_HEADERS.index('inventory_count')]).to eq 12
      end
    end

    context 'with stock at several locations' do
      let(:default_location) do
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          name: 'Main'
        )
      end
      let(:other_location) do
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          name: 'Warehouse B'
        )
      end
      let(:presenter) { described_class.new(product, variant, 0, [], [], store, [], default_stock_location: default_location) }

      before do
        variant.update!(track_inventory: true)
        variant.set_stock(12, false, default_location)
        variant.set_stock(5, true, other_location)
      end

      it 'carries only the given location on the full row' do
        expect(subject[described_class::CSV_HEADERS.index('inventory_count')]).to eq 12
        expect(subject[described_class::CSV_HEADERS.index('inventory_backorderable')]).to be false
        expect(subject[described_class::CSV_HEADERS.index('stock_location')]).to be_nil
      end

      it 'leaves the inventory columns blank when the given location holds no stock' do
        row = described_class.new(product, variant, 0, [], [], store, [], default_stock_location: Spree::StockLocation.create!(
          name: 'Location 4',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )).call

        expect(row.values_at(described_class::CSV_HEADERS.index('inventory_count'),
                             described_class::CSV_HEADERS.index('inventory_backorderable'))).to eq [nil, nil]
      end

      it 'writes a stock-only row naming any other location' do
        stock_level = variant.stock_levels.find_by!(stock_location: other_location)
        row = described_class.new(product, variant, 0, [], [], store, stock_level: stock_level).call

        expect(row.size).to eq described_class::CSV_HEADERS.size
        expect(row.compact).to contain_exactly(variant.sku, product.slug, 5, true, 'Warehouse B')
      end
    end

    context 'when the product is owned by a seller' do
      let(:seller) do
        Spree::Seller.create!(
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store,
          name: 'Acme Goods'
        )
      end
      let(:product) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }

      it "writes the seller's name on the first row" do
        expect(subject[5]).to eq 'Acme Goods'
      end

      it 'leaves seller_name blank on the following variant rows' do
        expect(described_class.new(product, variant, 1, properties, taxons, store, custom_fields).call[5]).to be_nil
      end
    end

    context 'when a shared-catalog variant is sold by a seller' do
      let(:seller) { Spree::Seller.create!(status: 'approved', terms_accepted_at: Time.current, store: store, name: 'Offer Co') }

      before { variant.update!(seller: seller) }

      it "writes the variant's own seller on its row, whatever the index" do
        expect(subject[5]).to eq 'Offer Co'
        expect(described_class.new(product, variant, 1, properties, taxons, store, custom_fields).call[5]).to eq 'Offer Co'
      end
    end

    context 'when the variant does not track inventory' do
      before { variant.update!(track_inventory: false) }

      it 'exports inventory_count as unlimited' do
        expect(subject[described_class::CSV_HEADERS.index('inventory_count')]).to eq '∞'
      end
    end

    context 'when the variant has option values' do
      let!(:color_option) { Spree::OptionType.create!(name: 'Color', label: 'Color', products: [product]) }
      let!(:size_option) { Spree::OptionType.create!(name: 'Size', label: 'Size', products: [product]) }

      let(:variant) do
        Spree::Variant.create!(
          sku: 'SKU-1',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          track_inventory: false,
          option_values: [red_color, small_size]
        )
      end

      let(:red_color) { Spree::OptionValue.create!(name: 'red', label: 'Red', option_type: color_option) }
      let(:small_size) { Spree::OptionValue.create!(name: 'small', label: 'Small', option_type: size_option) }

      context 'when index is zero' do
        it 'returns the options alongside the product-level fields' do
          expect(subject[2]).to eq product.name
          expect(subject[1]).to eq variant.sku
          expect(subject[32]).to eq 'Color'
          expect(subject[33]).to eq 'Red'
          expect(subject[34]).to eq 'Size'
          expect(subject[35]).to eq 'Small'
          expect(subject[36]).to eq nil
          expect(subject[37]).to eq nil
        end
      end

      context 'when index is not zero' do
        let(:presenter) { described_class.new(product, variant, 1, properties, taxons, store, custom_fields) }

        it 'returns nil for product-level fields' do
          expect(subject[2]).to be_nil # name
          expect(subject[4]).to be_nil # status
          expect(subject[5]).to be_nil # seller_name
        end

        it 'returns variant specific fields' do
          expect(subject[1]).to eq variant.sku
          expect(subject[12]).to eq '19.99'
          expect(subject[23]).to eq false
          expect(subject[32]).to eq 'Color'
          expect(subject[33]).to eq 'Red'
          expect(subject[34]).to eq 'Size'
          expect(subject[35]).to eq 'Small'
          expect(subject[36]).to eq nil
          expect(subject[37]).to eq nil
        end
      end
    end

    # Spree 6 uploads land on the product and reach a variant through
    # variant_media, never on variant.images.
    context 'with product-level media' do
      let!(:variant_images) { [] }
      let!(:product_media) { Array.new(2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product) } }
      let(:image_columns) { subject.values_at(*%w[image1_src image2_src image3_src].map { |name| described_class::CSV_HEADERS.index(name) }) }

      it 'exports the product gallery on the product row as original files the import can fetch' do
        expect(image_columns[0]).to include('/blobs/').and end_with(product_media[0].filename.to_s)
        expect(image_columns[1]).to end_with(product_media[1].filename.to_s)
        expect(image_columns[2]).to be_nil
      end

      it 'leaves out videos' do
        product_media[0].update_column(:media_type, 'video')
        product.reload

        expect(image_columns[0]).to end_with(product_media[1].filename.to_s)
        expect(image_columns[1]).to be_nil
      end

      context 'on a variant row' do
        let(:variant) { Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
        let(:presenter) { described_class.new(product, variant, 1, properties, taxons, store, custom_fields) }

        it 'exports only the media linked to the variant' do
          Spree::VariantMedia.create!(variant: variant, asset: product_media[1])

          expect(image_columns[0]).to end_with(product_media[1].filename.to_s)
          expect(image_columns[1]).to be_nil
        end

        it 'exports no images when none is linked' do
          expect(image_columns.compact).to be_empty
        end

        context 'when it is the first row' do
          let(:presenter) { described_class.new(product, variant, 0, properties, taxons, store, custom_fields) }

          it 'exports only the media linked to the variant' do
            Spree::VariantMedia.create!(variant: variant, asset: product_media[1])

            expect(image_columns.compact).to contain_exactly(end_with(product_media[1].filename.to_s))
          end

          it 'falls back to the product gallery when none is linked' do
            expect(image_columns.compact.size).to eq 2
          end
        end
      end
    end

    describe 'images host' do
      context 'when default host is set' do
        before do
          allow(Rails.application.routes).to receive(:default_url_options).and_return({ host: 'test.host' })
        end

        it 'returns images with default host' do
          expect(subject[29]).to start_with('http://test.host')
          expect(subject[30]).to start_with('http://test.host')
          expect(subject[31]).to start_with('http://test.host')
        end
      end

      context 'when there is no default host' do
        before do
          allow(Rails.application.routes).to receive(:default_url_options).and_return({})
        end

        it 'returns images with the store url' do
          expect(subject[29]).to start_with("http://#{store.url}")
          expect(subject[30]).to start_with("http://#{store.url}")
          expect(subject[31]).to start_with("http://#{store.url}")
        end

      end
    end
  end

  describe 'channels' do
    subject { presenter.call[described_class::CSV_HEADERS.index('channels')] }

    let!(:wholesale) { Spree::Channel.create!(name: 'Channel 1', store: store, code: 'wholesale') }

    before { store.channels.where(id: [store.default_channel.id, wholesale.id]).add_products(product.id) }

    it 'lists the codes of the channels the product is published on' do
      expect(subject).to eq "#{store.default_channel.code}, wholesale"
    end

    it 'is left out of a variant row' do
      row = described_class.new(product, variant, 1, properties, taxons, store, custom_fields).call

      expect(row[described_class::CSV_HEADERS.index('channels')]).to be_nil
    end
  end

  describe '#option_type' do
    let(:option_type) { Spree::OptionType.create!(name: 'option-type-3', label: 'Option Type 3') }

    before { product.option_types << option_type }

    it 'returns option type at given index' do
      expect(presenter.option_type(0)).to eq option_type
    end

    it 'returns nil for non-existent index' do
      expect(presenter.option_type(99)).to be_nil
    end
  end

  describe '#option_value' do
    let(:option_type) { Spree::OptionType.create!(name: 'option-type-4', label: 'Option Type 4') }
    let(:option_value) { Spree::OptionValue.create!(name: 'option-value-3', label: 'Option Value 3', option_type: option_type) }

    before do
      product.option_types << option_type
      variant.option_values << option_value
    end

    it 'returns option value presentation for given option type' do
      expect(presenter.option_value(option_type)).to eq option_value.label
    end

    it 'returns nil for option type without value' do
      expect(presenter.option_value(Spree::OptionType.create!(name: 'option-type-5', label: 'Option Type 5'))).to be_nil
    end
  end

  describe 'custom_fields' do
    context 'when index is zero' do
      let(:custom_fields) { ['value1', 'value2'] }
      let(:presenter) { described_class.new(product, variant, 0, properties, taxons, store, custom_fields) }

      it 'includes custom_fields at the end of the array' do
        result = presenter.call
        expect(result[-2]).to eq 'value1'
        expect(result[-1]).to eq 'value2'
      end
    end

    context 'when index is not zero' do
      let(:custom_fields) { ['value1', 'value2'] }
      let(:presenter) { described_class.new(product, variant, 1, properties, taxons, store, custom_fields) }

      it 'does not include custom_fields' do
        result = presenter.call
        expect(result).not_to include('value1')
        expect(result).not_to include('value2')
      end
    end
  end

  describe 'price_only mode (additional currency)' do
    let(:variant) { Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
    let(:presenter) { described_class.new(product, variant, 1, [], [], store, [], 'EUR') }

    before do
      variant.set_price('EUR', 58.99, 69.99)
    end

    it 'returns only slug, sku, price, compare_at_price, and currency' do
      result = presenter.call

      # Price fields populated
      expect(result[described_class::CSV_HEADERS.index('slug')]).to eq product.slug
      expect(result[described_class::CSV_HEADERS.index('sku')]).to eq variant.sku
      expect(result[described_class::CSV_HEADERS.index('price')]).to eq '58.99'
      expect(result[described_class::CSV_HEADERS.index('compare_at_price')]).to eq '69.99'
      expect(result[described_class::CSV_HEADERS.index('currency')]).to eq 'EUR'

      # Everything else nil
      expect(result[described_class::CSV_HEADERS.index('name')]).to be_nil
      expect(result[described_class::CSV_HEADERS.index('status')]).to be_nil
      expect(result[described_class::CSV_HEADERS.index('description')]).to be_nil
      expect(result[described_class::CSV_HEADERS.index('width')]).to be_nil
      expect(result[described_class::CSV_HEADERS.index('image1_src')]).to be_nil
      expect(result[described_class::CSV_HEADERS.index('option1_name')]).to be_nil
      expect(result[described_class::CSV_HEADERS.index('category1')]).to be_nil
    end

    it 'has the same number of columns as CSV_HEADERS' do
      result = presenter.call
      expect(result.size).to eq described_class::CSV_HEADERS.size
    end
  end

  describe 'product_type' do
    context 'when the product has a product type' do
      let(:product_type) { Spree::ProductType.create!(name: 'Digital') }
      let(:product) { spree_products(:shirt).tap { |product| product.update!(product_type: product_type) } }

      it 'exports the product type name' do
        result = presenter.call
        expect(result[28]).to eq 'Digital'
      end
    end

    context 'when the product has no product type' do
      let(:product) { spree_products(:shirt) }

      it 'exports a blank column' do
        result = presenter.call
        expect(result[28]).to be_nil
      end
    end
  end
end
