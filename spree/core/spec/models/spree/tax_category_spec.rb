require 'spec_helper'

describe Spree::TaxCategory, type: :model do
  context 'default tax category' do
    let(:tax_category) { create(:tax_category) }
    let(:new_tax_category) { create(:tax_category) }

    before do
      tax_category.update_column(:is_default, true)
    end

    it 'undefaults the previous default tax category' do
      new_tax_category.update(is_default: true)
      expect(new_tax_category.is_default).to be true

      tax_category.reload
      expect(tax_category.is_default).to be false
    end

    it 'refuses to clear the flag on the default, leaving the store a default' do
      expect(tax_category.update(is_default: false)).to be false
      expect(tax_category.errors).to be_of_kind(:is_default, :tax_category_default_required)
      expect(tax_category.reload.is_default).to be true
    end

    it 'refuses to set the flag on the default to null' do
      expect(tax_category.update(is_default: nil)).to be false
      expect(tax_category.errors).to be_of_kind(:is_default, :tax_category_default_required)
      expect(tax_category.reload.is_default).to be true
    end

    it 'undefaults the previous default tax category except when updating the existing default tax category' do
      tax_category.update!(description: 'Updated description')

      tax_category.reload
      expect(tax_category.is_default).to be true
    end
  end

  describe '.default' do
    it 'returns the default tax category' do
      tax_category = create(:tax_category, is_default: true)
      expect(Spree::TaxCategory.default).to eq(tax_category)
    end
  end

  describe 'store binding' do
    it 'falls back to the current store' do
      expect(create(:tax_category).store).to eq(@default_store)
    end

    it 'rejects a duplicate name within the same store, ignoring case, but allows it in another store' do
      create(:tax_category, name: 'Standard')

      expect(build(:tax_category, name: 'standard')).not_to be_valid
      expect(build(:tax_category, name: 'Standard', store: create(:store))).to be_valid
    end

    it 'ignores soft-deleted rows when checking the name' do
      create(:tax_category, name: 'Standard').destroy

      expect(build(:tax_category, name: 'Standard')).to be_valid
    end
  end

  describe '#destroy' do
    let!(:tax_category) { create(:tax_category) }
    let!(:tax_rate) { create(:tax_rate, tax_category: tax_category) }
    let!(:product) { create(:product, tax_category: tax_category) }
    let!(:variant) { create(:variant, product: product, tax_category: tax_category) }

    it 'removes all tax rates' do
      expect { tax_category.destroy }.to change { Spree::TaxRate.count }.by(-1)
    end

    it 'nullifies all products and variants' do
      expect { tax_category.destroy }.not_to change { Spree::Product.count }
      expect { tax_category.destroy }.not_to change { Spree::Variant.count }
      expect(product.reload.tax_category).to be_nil
      expect(variant.reload.tax_category).to be_nil
    end

    context 'when it is the default' do
      before { tax_category.update!(is_default: true) }

      it 'refuses, keeping its tax rates and products' do
        expect(tax_category.destroy).to be false
        expect(tax_category.errors[:base]).to include(I18n.t('spree.errors.messages.cannot_delete_default_tax_category'))
        expect(Spree::TaxCategory.default).to eq(tax_category)
        expect(tax_rate.reload).not_to be_deleted
        expect(product.reload.tax_category_id).to eq(tax_category.id)
      end

      it 'refuses even with the flag cleared in memory' do
        tax_category.is_default = false

        expect(tax_category.destroy).to be false
        expect(Spree::TaxCategory.default).to eq(tax_category)
      end

      it 'is deleted with its store' do
        store = create(:store)
        store_default = create(:tax_category, store: store, is_default: true)

        store.destroy!

        expect(Spree::TaxCategory.with_deleted.find(store_default.id)).to be_deleted
      end
    end

    context 'when another category is the default' do
      let!(:default_category) { create(:tax_category, is_default: true) }

      it 'leaves its products taxed by the default' do
        tax_category.destroy!

        expect(Spree::Product.find(product.id).tax_category).to eq(default_category)
        expect(Spree::Variant.find(variant.id).tax_category).to eq(default_category)
      end
    end
  end
end
