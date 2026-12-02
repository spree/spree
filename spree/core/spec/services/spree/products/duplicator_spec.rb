require 'spec_helper'

RSpec.describe Spree::Products::Duplicator do
  subject(:duplicate) { described_class.call(product: product.reload) }

  let(:store) { @default_store }

  let!(:product) { create(:product, tag_list: ['tag1', 'tag2'], status: :active) }

  let(:filepath) { File.expand_path('../../../fixtures/thinking-cat.jpg', __dir__) }
  let(:default_variant_image_params) do
    {
      viewable_id: product.default_variant.id,
      viewable_type: 'Spree::Variant',
      alt: 'position 1',
      position: 1
    }
  end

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
    before { create(:product, store: create(:store), sku: "OTHER-#{product.sku}") }

    it 'names the copy after a variant of its own store' do
      expect(duplicate.value.sku).to eq "COPY OF #{product.sku}"
    end
  end

  context 'when a variant of another seller in the store has a matching sku' do
    before { create(:product, seller: create(:seller, :approved), sku: "OTHER-#{product.sku}") }

    it 'names the copy after a variant of its own seller' do
      expect(duplicate.value.sku).to eq "COPY OF #{product.sku}"
    end
  end

  context 'when an earlier copy differs from the sku only in case' do
    before do
      product.default_variant.update!(sku: 'ABC')
      create(:product, sku: 'COPY OF abc')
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
    market = create(:market, store: store)
    product.update!(market_availability: 'all_except', market_ids: [market.prefixed_id])

    expect(duplicate.value.reload.available_in_market?(market)).to be false
  end

  it 'copies a restriction whose market was deleted since' do
    market = create(:market, store: store)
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
      expect(new_product.sku).to include 'COPY OF SKU'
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
    let(:option_type) { create(:option_type, name: 'MyOptionType') }
    let(:option_value1) { create(:option_value, name: 'OptionValue1', option_type: option_type) }
    let(:option_value2) { create(:option_value, name: 'OptionValue2', option_type: option_type) }

    let!(:variant1) { create(:variant, product: product, option_values: [option_value1], barcode: 'v1-123') }
    let!(:variant2) { create(:variant, product: product, option_values: [option_value2], barcode: 'v2-456') }

    let(:new_product) { duplicate.value }

    before do
      variant1.stock_levels.last.update!(count_on_hand: 100, backorderable: true)
      variant2.stock_levels.last.update!(count_on_hand: 200, backorderable: false)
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

    # A clone belongs to the operator, so it must not carry a seller's listing
    # across: `dup` would copy their id, their cost price and an `active`
    # status, producing a live offer nobody submitted
    # (docs/plans/6.0-seller-master-catalog-listings.md).
    context 'when the product carries a seller offer' do
      let(:seller) { create(:seller, :approved, store: Spree::Store.default) }
      let!(:offer) do
        create(:variant, product: product, seller: seller, status: 'active', cost_price: 4)
      end

      it 'clones the offer as an ordinary first-party row' do
        new_product = described_class.call(product: product.reload).value
        cloned = new_product.variants.detect { |variant| variant.cost_price == 4 }

        expect(cloned).to be_present
        expect(cloned.resolved_seller).to be_nil
        expect(cloned.status).to eq('active')
      end

      # The copy is first-party, so its name must not clash with an earlier
      # first-party copy of the same offer.
      it 'names a second copy apart from the first' do
        offer.update!(sku: 'OFFER-A')

        first = described_class.call(product: product.reload)
        second = described_class.call(product: product.reload)

        expect(first).to be_success
        expect(second).to be_success
        expect(second.value.variants.map(&:sku)).to include('COPY OF COPY OF OFFER-A')
      end

      # SKUs are unique per seller, so two sellers' offers may share one; their
      # copies are both first-party and must not.
      it 'gives offers that share a SKU distinct copies' do
        offer.update!(sku: 'SHARED')
        other_seller = create(:seller, :approved, store: Spree::Store.default)
        create(:variant, product: product, seller: other_seller, status: 'active', sku: 'SHARED')

        new_product = described_class.call(product: product.reload).value
        skus = new_product.variants.map(&:sku)

        expect(skus).to include('COPY OF SHARED', 'COPY OF COPY OF SHARED')
        expect(skus.uniq.size).to eq(skus.size)
      end

      it 'keeps a draft or archived source off sale' do
        offer.update!(status: 'archived')
        draft = create(:variant, product: product, seller: seller, status: 'draft', cost_price: 6)

        new_product = described_class.call(product: product.reload).value

        expect(new_product.variants.detect { |variant| variant.cost_price == 4 }).to be_archived
        expect(new_product.variants.detect { |variant| variant.cost_price == draft.cost_price }).to be_draft
      end

      it 'copies an offer awaiting review as a draft' do
        offer.update!(status: 'proposed')

        new_product = described_class.call(product: product.reload).value

        expect(new_product.variants.detect { |variant| variant.cost_price == 4 }).to be_draft
      end

      it 'leaves the original offer alone' do
        described_class.call(product: product.reload)

        expect(offer.reload.resolved_seller).to eq(seller)
        expect(offer).to be_active
      end
    end
  end
end
