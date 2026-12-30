require 'spec_helper'

describe 'Variant scopes', type: :model do
  use_record_fixtures :catalog

  let!(:product_1) { spree_products(:shirt).tap { |record| record.update!(name: 'First product') } }
  let!(:product_2) { spree_products(:cap).tap { |record| record.update!(name: 'Second product') } }
  let!(:product_3) { spree_products(:belt).tap { |record| record.update!(name: 'Third product') } }

  let!(:variant_1) { create_variant(product: product_1, sku: 'first_variant_red') }
  let!(:variant_2) { create_variant(product: product_2, sku: 'second_variant_green') }
  let!(:variant_3) { create_variant(product: product_3, sku: 'third_variant_blue') }

  describe '#product_name_or_sku_cont' do
    it 'finds variants by part of the product name', :aggregate_failures do
      expect(Spree::Variant.product_name_or_sku_cont('Second')).to include(variant_2)
      expect(Spree::Variant.product_name_or_sku_cont('First')).not_to include(variant_2, variant_3)
      expect(Spree::Variant.product_name_or_sku_cont('product')).to include(variant_1, variant_2, variant_3)
    end

    it 'finds variants by part of the SKU', :aggregate_failures do
      expect(Spree::Variant.product_name_or_sku_cont('blue')).to include(variant_3)
      expect(Spree::Variant.product_name_or_sku_cont('green')).not_to include(variant_1, variant_3)
      expect(Spree::Variant.product_name_or_sku_cont('variant')).to include(variant_1, variant_2, variant_3)
    end

    it 'returns no variants when products name does not match any' do
      variants = Spree::Variant.product_name_or_sku_cont('White dress')
      expect(variants).not_to include(variant_1, variant_2, variant_3)
      expect(variants.count).to eq(0)
    end

    context 'when using translations' do
      before do
        I18n.with_locale(:pl) do
          product_1.update!(name: 'Produkt pierwszy')
          product_2.update!(name: 'Produkt drugi')
          product_3.update!(name: 'Produkt trzeci')
        end
      end

      it 'finds variants by the translated product name', :aggregate_failures do
        I18n.with_locale(:pl) do
          expect(Spree::Variant.product_name_or_sku_cont('Drugi')).to include(variant_2)
          expect(Spree::Variant.product_name_or_sku_cont('Pierwszy')).not_to include(variant_2, variant_3)
        end
      end
    end
  end

  describe '#search_by_product_name_or_sku' do
    it 'returns variants based on products name' do
      expect(Spree::Variant.search_by_product_name_or_sku('Second')).to include(variant_2)
    end
  end
end
