require 'spec_helper'

RSpec.describe Spree::Brand, type: :model do
  let(:store) { @default_store }

  describe 'slug' do
    it 'comes from the name when none is given' do
      expect(create(:brand, name: 'Black & Decker').slug).to eq('black-and-decker')
    end

    it 'keeps a slug that is given, normalized' do
      expect(create(:brand, name: 'Bosch', slug: 'Bosch Tools').slug).to eq('bosch-tools')
    end

    it 'stays the same when the brand is renamed' do
      brand = create(:brand, name: 'Bosch')
      brand.update!(name: 'Robert Bosch')

      expect(brand.slug).to eq('bosch')
    end

    it 'is unique within a store, whatever the case' do
      create(:brand, name: 'Bosch')
      brand = build(:brand, name: 'Other', slug: 'BOSCH')

      expect(brand).not_to be_valid
      expect(brand.errors[:slug]).to be_present
    end

    it 'may repeat in another store' do
      create(:brand, name: 'Bosch')
      other_store = create(:store)

      expect(build(:brand, name: 'Bosch', store: other_store)).to be_valid
    end

    it 'finds the brand by an old slug after it changes' do
      brand = create(:brand, name: 'Bosch')
      brand.update!(slug: 'bosch-tools')

      expect(store.brands.friendly.find('bosch')).to eq(brand)
    end

    it "keeps each store's brand when both share a slug and one changes it" do
      other_store = create(:store)
      brand = create(:brand, name: 'Nike')
      other = create(:brand, name: 'Nike', store: other_store)

      other.update!(slug: 'nike-sportswear')

      expect([brand.reload.slug, other.reload.slug]).to eq(%w[nike nike-sportswear])
      expect(store.brands.friendly.find('nike')).to eq(brand)
      expect(other_store.brands.friendly.find('nike')).to eq(other)
      expect { store.brands.friendly.find('nike-sportswear') }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe 'products' do
    it 'keeps them and clears their brand when the brand is deleted' do
      brand = create(:brand)
      product = create(:product, brand: brand)

      brand.destroy!

      expect(product.reload.brand_id).to be_nil
    end

    it 'clears the brand of deleted products too' do
      brand = create(:brand)
      product = create(:product, brand: brand)
      product.destroy!

      brand.destroy!

      expect(Spree::Product.with_deleted.find(product.id).brand_id).to be_nil
    end

    it 'lists only products that are not deleted' do
      brand = create(:brand)
      product = create(:product, brand: brand)
      create(:product, brand: brand).destroy!

      expect(brand.products).to contain_exactly(product)
    end
  end

  describe 'events' do
    it 'publishes its lifecycle events' do
      expect(described_class.lifecycle_event_actions).to contain_exactly(:created, :updated, :deleted)
    end
  end
end
