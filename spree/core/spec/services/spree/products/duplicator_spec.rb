require 'spec_helper'

RSpec.describe Spree::Products::Duplicator do
  use_record_fixtures

  subject(:duplicate) { described_class.call(product: product.reload) }

  let(:store) { @default_store }

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(tag_list: %w[tag1 tag2], status: :active) } }

  let(:filepath) { File.expand_path('../../../fixtures/thinking-cat.jpg', __dir__) }
  let(:default_variant_image_params) do
    {
      viewable_id: product.default_variant.id,
      viewable_type: 'Spree::Variant',
      alt: 'position 1',
      position: 1
    }
  end

  # The copy of a variant fails validation when its stock location also adds a
  # level for every new variant by itself.
  before { spree_stock_locations(:warehouse).update!(propagate_all_variants: false) }

  before do
    file = File.open(filepath)
    new_image = Spree::Media.new(default_variant_image_params)
    new_image.attachment.attach(io: file, filename: File.basename(file))
    new_image.save!

    product.default_variant.update!(barcode: '1234567890')
    product.default_variant.stock_levels.last.update!(count_on_hand: 100, backorderable: true)
  end

  it { is_expected.to be_success }

  it 'duplicates the product' do
    expect { duplicate }.to change { Spree::Product.count }.by(1)
  end

  it 'duplicates already duplicated product' do
    expect { 3.times { described_class.call(product: product) } }.to change { Spree::Product.count }.by(3)
  end

  context 'when a variant in another store has a matching sku' do
    before do
      Spree::Product.create!(
        name: 'Product 1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other),
        sku: "OTHER-#{product.sku}"
      )
    end

    it 'names the copy after a variant of its own store' do
      expect(duplicate.value.sku).to eq "COPY OF #{product.sku}"
    end
  end

  context 'when a variant of another seller in the store has a matching sku' do
    before { spree_products(:cap).tap { |record| record.update!(seller: spree_sellers(:northwind), sku: "OTHER-#{product.sku}") } }

    it 'names the copy after a variant of its own seller' do
      expect(duplicate.value.sku).to eq "COPY OF #{product.sku}"
    end
  end

  context 'when an earlier copy differs from the sku only in case' do
    before do
      product.default_variant.update!(sku: 'ABC')
      spree_products(:cap).tap { |product| product.update!(sku: 'COPY OF abc') }
    end

    it 'counts it as taken, as the SKU uniqueness check does' do
      expect(duplicate.value.sku).to eq 'COPY OF COPY OF abc'
    end
  end

  context 'when the sku contains a wildcard character' do
    before { product.default_variant.update!(sku: 'SKU_1') }

    it 'advances the copy name on every duplication' do
      first_copy = duplicate.value
      second_copy = described_class.call(product: product.reload).value

      expect(first_copy.sku).to eq 'COPY OF SKU_1'
      expect(second_copy.sku).to eq 'COPY OF COPY OF SKU_1'
    end
  end

  # A copy that lost the restriction would be on sale where the original may not be.
  it 'keeps the market restriction' do
    market = Spree::Market.create!(
      countries: [Spree::Country.by_iso('FR')],
      name: 'Market 1',
      currency: 'USD',
      default_locale: 'en',
      store: store
    )
    product.update!(market_availability: 'all_except', market_ids: [market.prefixed_id])

    expect(duplicate.value.reload.available_in_market?(market)).to be false
  end

  it 'copies a restriction whose market was deleted since' do
    market = Spree::Market.create!(
      countries: [Spree::Country.by_iso('DE')],
      name: 'Market 2',
      currency: 'USD',
      default_locale: 'en',
      store: store
    )
    product.update!(market_availability: 'only', market_ids: [market.prefixed_id])
    market.destroy

    expect(duplicate).to be_success
    expect(duplicate.value.reload.market_availability_market_ids).to eq([market.id])
  end

  describe 'stock level duplication' do
    # A promise belongs to the order that made it. Copied onto the duplicate,
    # it would open holding stock for somebody else's order.
    it 'starts the copy with no stock and no promise' do
      original = product.variants.first
      level = original.stock_levels.first
      level.update_columns(count_on_hand: 7, allocated_count: 3)

      new_product = subject.value

      new_product.variants.flat_map(&:stock_levels).each do |copy|
        expect(copy.count_on_hand).to eq(0)
        expect(copy.allocated_count).to eq(0)
      end
    end
  end

  describe 'image duplication' do
    it 'clones images by default' do
      expect { duplicate }.to change { Spree::Media.count }.by(1)
    end

    context 'when excluding images from cloning' do
      subject(:duplicate) { described_class.call(product: product, include_images: false) }

      it 'doesn\'t clone images' do
        expect { duplicate }.not_to change(Spree::Media, :count)
      end
    end
  end

  describe 'product attributes' do
    let!(:new_product) { duplicate.value }

    it 'always sets the product as draft' do
      expect(new_product).to be_draft
    end

    it 'sets an unique name' do
      expect(new_product.name).to eql "COPY OF #{product.name}"
    end

    it 'sets an unique sku' do
      expect(new_product.sku).to include 'COPY OF SHIRT'
    end

    it 'copies tags' do
      expect(new_product.tag_list).to match_array(['tag1', 'tag2'])
    end

    it 'clones barcode' do
      expect(new_product.barcode).to eq('1234567890')
    end

    it 'clones backorderable and sets stock to 0' do
      expect(new_product.default_variant).to be_backorderable
      expect(new_product.default_variant.total_on_hand).to eq(0)
    end
  end

  describe 'product prices' do
    let(:new_product) { duplicate.value }

    before do
      product.default_variant.set_price('USD', 10.99, 11.99)
      product.default_variant.set_price('GBP', 8.99, 9.99)
    end

    it 'clones prices' do
      expect(duplicate).to be_success

      usd_price = new_product.default_variant.price_in('USD')
      expect(usd_price.amount).to eq(10.99)
      expect(usd_price.compare_at_amount).to eq(11.99)

      gbp_price = new_product.default_variant.price_in('GBP')
      expect(gbp_price.amount).to eq(8.99)
      expect(gbp_price.compare_at_amount).to eq(9.99)
    end
  end

  describe 'store' do
    let!(:new_product) { duplicate.value }

    it { expect(new_product.store).to eq store }
  end

  context 'with variants' do
    let(:option_type) { Spree::OptionType.create!(label: 'Option Type 1', name: 'MyOptionType') }
    let(:option_value1) { Spree::OptionValue.create!(label: 'Option Value 1', name: 'OptionValue1', option_type: option_type) }
    let(:option_value2) { Spree::OptionValue.create!(label: 'Option Value 2', name: 'OptionValue2', option_type: option_type) }

    let!(:variant1) do
      Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [option_value1],
        barcode: 'v1-123'
      )
    end
    let!(:variant2) do
      Spree::Variant.create!(
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [option_value2],
        barcode: 'v2-456'
      )
    end

    let(:new_product) { duplicate.value }

    before do
      variant1.set_stock(100, true, spree_stock_locations(:warehouse))
      variant2.set_stock(200, false, spree_stock_locations(:warehouse))
    end

    it 'duplicates the variants' do
      # will change the count by 3, since there will be a default variant as well
      expect { duplicate }.to change { Spree::Variant.count }.by(3)
    end

    it 'doesn\'t duplicate the option values' do
      expect { duplicate }.to change { Spree::OptionValue.count }.by(0)
    end

    it 'clones barcodes' do
      expect(new_product.variants.pluck(:barcode)).to contain_exactly('1234567890', 'v1-123', 'v2-456')
    end

    it 'clones backorderable and sets stock to 0' do
      variant1_copy = new_product.variants.find_by!(barcode: 'v1-123')
      expect(variant1_copy).to be_backorderable
      expect(variant1_copy.total_on_hand).to eq(0)

      variant2_copy = new_product.variants.find_by!(barcode: 'v2-456')
      expect(variant2_copy).not_to be_backorderable
      expect(variant2_copy.total_on_hand).to eq(0)
    end

    describe 'image duplication' do
      let(:variant1_image_params) do
        {
          viewable_id: variant1.id,
          viewable_type: 'Spree::Variant',
          alt: 'position 1',
          position: 1
        }
      end

      let(:variant2_image_params) do
        {
          viewable_id: variant2.id,
          viewable_type: 'Spree::Variant',
          alt: 'position 2',
          position: 2
        }
      end

      before do
        file = File.open(filepath)
        variant1_image = Spree::Media.new(variant1_image_params)
        variant1_image.attachment.attach(io: file, filename: File.basename(file))
        variant1_image.save!

        file = File.open(filepath)
        variant2_image = Spree::Media.new(variant2_image_params)
        variant2_image.attachment.attach(io: file, filename: File.basename(file))
        variant2_image.save!
      end

      it 'clones images by default' do
        expect { duplicate }.to change(Spree::Media, :count).by(3)
      end

      context 'when excluding images from cloning' do
        subject(:duplicate) { described_class.call(product: product, include_images: false) }

        it 'doesn\'t clone images' do
          expect { duplicate }.not_to change(Spree::Media, :count)
        end
      end
    end

    describe 'variant prices' do
      let(:new_product) { duplicate.value }

      before do
        variant1.set_price('USD', 14.99, 15.99)
        variant1.set_price('GBP', 12.99, 13.99)

        variant2.set_price('USD', 15.99, 16.99)
        variant2.set_price('GBP', 13.99, 14.99)
      end

      it 'clones prices' do
        expect(duplicate).to be_success

        variant1_usd_price = variant1.price_in('USD')
        expect(variant1_usd_price.amount).to eq(14.99)
        expect(variant1_usd_price.compare_at_amount).to eq(15.99)

        variant1_gbp_price = variant1.price_in('GBP')
        expect(variant1_gbp_price.amount).to eq(12.99)
        expect(variant1_gbp_price.compare_at_amount).to eq(13.99)

        variant2_usd_price = variant2.price_in('USD')
        expect(variant2_usd_price.amount).to eq(15.99)
        expect(variant2_usd_price.compare_at_amount).to eq(16.99)

        variant2_gbp_price = variant2.price_in('GBP')
        expect(variant2_gbp_price.amount).to eq(13.99)
        expect(variant2_gbp_price.compare_at_amount).to eq(14.99)
      end
    end
  end
end
