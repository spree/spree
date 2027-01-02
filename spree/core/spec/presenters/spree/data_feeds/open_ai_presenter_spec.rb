require 'spec_helper'

RSpec.describe Spree::DataFeeds::OpenAiPresenter do
  use_record_fixtures

  let(:store) { @default_store }
  let(:market) { store.default_market }
  let(:data_feed) { Spree::DataFeed::OpenAi.create!(name: 'ChatGPT', active: true, store: store, market: market) }
  let(:product) { spree_products(:shirt).tap { |product| product.update_columns(available_on: Date.current) } }
  let(:option_type) { Spree::OptionType.create!(store: store, name: 'size', label: 'Size') }
  let(:small) { Spree::OptionValue.create!(name: 'small', label: 'Small', option_type: option_type) }
  let(:large) { Spree::OptionValue.create!(name: 'large', label: 'Large', option_type: option_type) }
  let!(:variant) { create_variant_with_image(option_values: [small], price: BigDecimal('79.99')) }
  let!(:other_variant) { create_variant_with_image(option_values: [large], price: BigDecimal('89.99')) }
  let!(:delivery_method) { spree_delivery_methods(:ups) }
  let(:presenter) do
    described_class.new(data_feed, channel: store.default_channel, market: market, locale: market.default_locale, origin: 'https://shop.example.com')
  end

  before do
    # The shirt's own variant, which has no options.
    product.variants.where.not(id: [variant.id, other_variant.id]).destroy_all
    update_stock(count_on_hand: 10, backorderable: false)
  end

  def create_variant_with_image(price:, **attributes)
    create_variant(product: product, prices: [{ currency: 'USD', amount: price }], **attributes).tap do |variant|
      Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
    end
  end

  def update_stock(attributes)
    Spree::StockLevel.where(variant_id: product.reload.variants.ids).update_all(attributes)
  end

  def add_field(key, value)
    definition = create_custom_field_definition(store: store, label: key, key: key)
    Spree::CustomFields::ShortText.create!(resource: product, custom_field_definition: definition, value: value)
  end

  def generate
    Spree::Current.set(store: store, channel: store.default_channel, market: market, currency: market.currency, locale: market.default_locale) do
      I18n.with_locale(market.default_locale) { presenter.call }
    end
  end

  let(:items) { generate.lines.map { |line| JSON.parse(line) }.index_by { |item| item['item_id'] } }
  let(:item) { items.fetch(variant.prefixed_id) }

  it 'writes one line for each variant, with what OpenAI requires' do
    product.update!(description: '<p>Soft cotton.</p><p>Machine <strong>washable</strong>.</p>')

    expect(items.keys).to contain_exactly(variant.prefixed_id, other_variant.prefixed_id)
    expect(presenter.item_count).to eq(2)
    expect(item).to include(
      'title' => "#{product.name} - Small",
      'description' => "Soft cotton.\nMachine washable.",
      'url' => "https://shop.example.com/#{market.default_country.iso.downcase}/#{market.default_locale}" \
               "/products/#{product.slug}?variant=#{variant.prefixed_id}",
      'seller_name' => store.name,
      'image_url' => a_string_starting_with('http'),
      'availability' => 'in_stock',
      'price' => "79.99 #{market.currency}",
      'target_countries' => market.country_codes,
      'is_eligible_search' => true,
      'is_eligible_checkout' => false
    )
  end

  it 'groups the variants of a product' do
    expect(item).to include(
      'group_id' => product.prefixed_id, 'listing_has_variations' => true, 'variant_dict' => { 'Size' => 'Small' }
    )
  end

  it 'does not group a product with one variant' do
    other_variant.destroy!

    expect(item.keys).not_to include('group_id', 'listing_has_variations', 'variant_dict')
    expect(item['url']).to end_with("/products/#{product.slug}")
  end

  it 'cuts a title and a description at the length OpenAI takes' do
    product.update!(name: 'a' * 200, description: 'b' * 6000)

    expect(item['title'].length).to eq(150)
    expect(item['description'].length).to eq(5000)
  end

  it 'describes a product without a description by its title' do
    product.update!(description: '')

    expect(item['description']).to eq(item['title'])
  end

  describe 'price' do
    let(:price) { variant.prices.find_by!(currency: market.currency) }

    it 'sends a reduced price as the sale price, beside the regular one' do
      price.update!(amount: BigDecimal('59.99'), compare_at_amount: BigDecimal('79.99'))

      expect(item).to include('price' => "79.99 #{market.currency}", 'sale_price' => "59.99 #{market.currency}")
    end

    it 'sends no sale price otherwise' do
      expect(item).not_to have_key('sale_price')
    end

    it 'leaves out a free variant, since OpenAI takes no zero price' do
      price.update!(amount: 0)

      expect(items.keys).to eq([other_variant.prefixed_id])
    end
  end

  describe 'availability' do
    it 'is backorder without stock when the variant takes backorders' do
      update_stock(count_on_hand: 0, backorderable: true)

      expect(item['availability']).to eq('backorder')
    end

    it 'is out of stock without either' do
      update_stock(count_on_hand: 0, backorderable: false)

      expect(item['availability']).to eq('out_of_stock')
    end

    it 'is a pre-order, even with no ship date' do
      variant.update!(preorderable: true, preorder_ships_at: nil)

      expect(item['availability']).to eq('pre_order')
    end
  end

  describe 'custom fields' do
    it 'sends the ones OpenAI knows, and no others' do
      add_field('brand', 'Nike')
      add_field('mpn', 'NK-100')
      add_field('condition', 'Refurbished')
      add_field('internal_note', 'secret')

      expect(item).to include('brand' => 'Nike', 'mpn' => 'NK-100', 'condition' => 'refurbished')
      expect(item).not_to have_key('internal_note')
    end

    it "leaves out a field that the variant's own option already answers" do
      add_field('size', 'Small to Large')
      add_field('color', 'Black')

      expect(item).to include('color' => 'Black', 'variant_dict' => { 'Size' => 'Small' })
      expect(item).not_to have_key('size')
    end

    it "sends the variant's own brand when brand is an option" do
      option_type.update!(name: 'brand', label: 'Brand')
      add_field('brand', 'Nike')

      expect(item).to include('brand' => 'Small', 'variant_dict' => { 'Brand' => 'Small' })
    end

    it 'leaves out a value OpenAI does not take, and a brand the product does not have' do
      add_field('condition', 'like new')

      expect(item.keys).not_to include('condition', 'brand')
    end
  end

  it "sends the variant's GTIN" do
    variant.update!(barcode: '0 36000-29145-2')

    expect(item['gtin']).to eq('036000291452')
  end

  it "names the variant's seller on a marketplace" do
    product.update_columns(seller_id: spree_sellers(:northwind).id)

    expect(item['seller_name']).to eq('Northwind Traders')
  end
end
