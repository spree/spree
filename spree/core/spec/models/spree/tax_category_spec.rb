require 'spec_helper'

describe Spree::TaxCategory, type: :model do
  use_record_fixtures

  context 'default tax category' do
    let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
    let(:new_tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 2') }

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
      tax_category = Spree::TaxCategory.create!(name: 'Tax Category 3', is_default: true)
      expect(Spree::TaxCategory.default).to eq(tax_category)
    end
  end

  describe 'store binding' do
    without_record_fixtures

    it 'falls back to the current store' do
      expect(Spree::TaxCategory.create!(name: 'Tax Category 4').store).to eq(@default_store)
    end

    it 'rejects a duplicate name within the same store, ignoring case, but allows it in another store' do
      Spree::TaxCategory.create!(name: 'Standard')

      expect(Spree::TaxCategory.new(name: 'standard')).not_to be_valid
      expect(Spree::TaxCategory.new(
               name: 'Standard',
               store: Spree::Store.create!(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com',
                                           mail_from_address: 'no-reply@example.com',
                                           default_currency: 'USD', supported_currencies: 'USD,EUR,GBP')
             )).to be_valid
    end

    it 'ignores soft-deleted rows when checking the name' do
      Spree::TaxCategory.create!(name: 'Standard').destroy

      expect(Spree::TaxCategory.new(name: 'Standard')).to be_valid
    end
  end

  describe '#destroy' do
    let!(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 10') }
    let!(:tax_rate) { Spree::TaxRate.create!(name: 'Tax Rate 1', country_code: 'US', amount: 0.1, tax_category: tax_category) }
    let!(:product) { spree_products(:shirt).tap { |product| product.update!(tax_category: tax_category) } }
    let!(:variant) do
      Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        tax_category: tax_category
      )
    end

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
        store = Spree::Store.create!(
          name: 'Outlet',
          code: 'outlet',
          url: 'outlet.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD'
        )
        store_default = Spree::TaxCategory.create!(name: 'Tax Category 11', store: store, is_default: true)

        store.destroy!

        expect(Spree::TaxCategory.with_deleted.find(store_default.id)).to be_deleted
      end
    end

    context 'when another category is the default' do
      let!(:default_category) { Spree::TaxCategory.create!(name: 'Tax Category 12', is_default: true) }

      it 'leaves its products taxed by the default' do
        tax_category.destroy!

        expect(Spree::Product.find(product.id).tax_category).to eq(default_category)
        expect(Spree::Variant.find(variant.id).tax_category).to eq(default_category)
      end
    end
  end
end
