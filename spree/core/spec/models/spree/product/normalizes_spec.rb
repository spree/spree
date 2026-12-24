require 'spec_helper'

describe Spree::Product, type: :model do
  use_record_fixtures :catalog

  let!(:store) { Spree::Store.default }

  describe 'normalizes :name' do
    it 'strips leading and trailing whitespace' do
      product = Spree::Product.new(
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        name: '  Test Product  '
      )
      expect(product.name).to eq('Test Product')
    end

    it 'squishes multiple spaces' do
      product = Spree::Product.new(
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        name: 'Test   Multiple   Spaces'
      )
      expect(product.name).to eq('Test Multiple Spaces')
    end

    it 'converts empty string to nil' do
      product = Spree::Product.new(sku: 'PRODUCT-3', status: 'active', prices: [{ currency: 'USD', amount: 19.99 }], name: '   ')
      expect(product.name).to be_nil
    end

    context 'with always_use_translations enabled' do
      before do
        Spree::Config.always_use_translations = true
      end

      after do
        Spree::Config.always_use_translations = false
        I18n.locale = :en
      end

      it 'creates a product with translated name without NotNullViolation' do
        I18n.locale = :en
        product = spree_products(:shirt).tap { |product| product.update!(name: '  English Name  ') }
        expect(product.name).to eq('English Name')
        expect(product.persisted?).to be true
      end

      it 'normalizes translated names across locales' do
        I18n.locale = :en
        product = spree_products(:shirt).tap { |product| product.update!(name: 'English Name') }

        I18n.locale = :de
        product.name = '  German Name  '
        product.save!

        expect(product.name).to eq('German Name')

        I18n.locale = :en
        expect(product.name).to eq('English Name')
      end
    end
  end
end
