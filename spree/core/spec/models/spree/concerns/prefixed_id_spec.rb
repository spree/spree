require 'spec_helper'

RSpec.describe Spree::PrefixedId do
  use_record_fixtures

  describe '.prefixed_id?' do
    it 'returns true for valid prefixed ID strings' do
      expect(described_class.prefixed_id?('prod_86Rf07xd4z')).to be true
      expect(described_class.prefixed_id?('tc_abc123XYZ')).to be true
      expect(described_class.prefixed_id?('seti_123')).to be true
    end

    it 'returns false for non-prefixed strings' do
      expect(described_class.prefixed_id?('12345')).to be false
      expect(described_class.prefixed_id?('')).to be false
      expect(described_class.prefixed_id?('no-underscore')).to be false
    end

    it 'returns false for non-string values' do
      expect(described_class.prefixed_id?(123)).to be false
      expect(described_class.prefixed_id?(nil)).to be false
    end
  end

  describe '.has_prefix_id' do
    let(:model_class) do
      Class.new do
        include Spree::PrefixedId

        def self.name = 'Spree::SizeGuide'
      end
    end

    it 'accepts lowercase letters' do
      model_class.has_prefix_id :sizeguide

      expect(model_class._prefix_id_prefix).to eq('sizeguide')
    end

    it 'refuses a prefix its own IDs could not be decoded with' do
      expect { model_class.has_prefix_id :size_guide }.to raise_error(ArgumentError, /Spree::SizeGuide.*"size_guide".*lowercase letters only/)
      expect { model_class.has_prefix_id :sg2 }.to raise_error(ArgumentError, /lowercase letters only/)
    end
  end

  describe '.prefixed_id_for' do
    it 'encodes a raw id without loading the row' do
      cart = spree_carts(:empty)

      expect(Spree::Cart.prefixed_id_for(cart.id)).to eq(cart.prefixed_id)
      expect(Spree::Cart.prefixed_id_for(cart.id.to_s)).to eq(cart.prefixed_id)
      expect(Spree::Cart.prefixed_id_for(nil)).to be_nil
    end

    it 'answers nil for a model without a prefix, never a bare `_<sqid>`' do
      expect(Spree::RoleUser.prefixed_id_for(1)).to be_nil
    end

    it 'answers nil for a key it cannot encode' do
      expect(Spree::Cart.prefixed_id_for(-1)).to be_nil
      expect(Spree::Cart.prefixed_id_for(2**70)).to be_nil
      expect(Spree::Cart.prefixed_id_for('abc')).to be_nil
    end
  end

  describe '#prefixed_id' do
    it 'returns a prefixed ID for persisted records' do
      product = spree_products(:shirt)
      expect(product.prefixed_id).to start_with('prod_')
    end

    it 'returns nil for unsaved records' do
      product = Spree::Product.new(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }]
      )
      expect(product.prefixed_id).to be_nil
    end

    it 'returns nil for a model without a prefix' do
      expect(Spree::RoleUser.new(id: 1).prefixed_id).to be_nil
    end

    it 'gives the models the API serializes their own prefix' do
      expect(Spree::OauthAccessToken.prefixed_id_for(1)).to start_with('oauthtok_')
      expect(Spree::PriceHistory.prefixed_id_for(1)).to start_with('pricehist_')
    end
  end

  describe '#assign_attributes — prefixed ID resolution' do
    context 'with belongs_to foreign keys' do
      let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }

      it 'resolves prefixed ID for a belongs_to association' do
        product = spree_products(:shirt)
        product.assign_attributes(tax_category_id: tax_category.prefixed_id)
        expect(product.tax_category_id).to eq(tax_category.id)
      end

      it 'leaves integer IDs untouched' do
        product = spree_products(:shirt)
        product.assign_attributes(tax_category_id: tax_category.id)
        expect(product.tax_category_id).to eq(tax_category.id)
      end
    end

    context 'with non-FK columns ending in _id' do
      it 'preserves string values that look like prefixed IDs' do
        payment_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: Spree::Store.default)
        session = Spree::PaymentSetupSession.new(
          customer: spree_customers(:jane),
          status: 'pending',
          external_id: 'seti_test_1',
          external_client_secret: 'seti_secret_1',
          payment_method: payment_method
        )
        session.assign_attributes(external_id: 'seti_123abc')

        expect(session.external_id).to eq('seti_123abc')
      end
    end

    context 'with has_many _ids setters' do
      let(:category1) { Spree::Category.create!(name: 'Category 1') }
      let(:category2) { Spree::Category.create!(name: 'Category 2') }

      it 'resolves prefixed IDs for has_many associations' do
        product = spree_products(:shirt)
        product.assign_attributes(category_ids: [category1.prefixed_id, category2.prefixed_id])
        expect(product.category_ids).to contain_exactly(category1.id, category2.id)
      end

      it 'passes through values for non-existent associations' do
        payment_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: Spree::Store.default)
        session = Spree::PaymentSetupSession.new(
          customer: spree_customers(:jane),
          status: 'pending',
          external_id: 'seti_test_2',
          external_client_secret: 'seti_secret_2',
          payment_method: payment_method
        )

        # external_ids doesn't map to any association — values should pass through unchanged
        session.assign_attributes(external_id: 'seti_test456')
        expect(session.external_id).to eq('seti_test456')
      end
    end
  end

  describe '.find_by_prefix_id!' do
    it 'finds a record by prefixed ID' do
      product = spree_products(:shirt)
      found = Spree::Product.find_by_prefix_id!(product.prefixed_id)
      expect(found).to eq(product)
    end

    it 'raises RecordNotFound for invalid prefixed ID' do
      expect {
        Spree::Product.find_by_prefix_id!('prod_nonexistent99')
      }.to raise_error(ActiveRecord::RecordNotFound)
    end

    # The API reads it to tell a caller who sent a database number what an ID looks like.
    it 'records the value as the caller sent it' do
      expect { Spree::Product.find_by_prefix_id!(42) }.to raise_error(ActiveRecord::RecordNotFound) { |error| expect(error.id).to eq('42') }
      expect { Spree::Product.find_by_param!('42') }.to raise_error(ActiveRecord::RecordNotFound) { |error| expect(error.id).to eq('42') }
    end
  end

  describe '.decode_prefixed_id' do
    it 'decodes a prefixed ID to its record id' do
      expect(described_class.decode_prefixed_id(Spree::Product.prefixed_id_for(42))).to eq(42)
    end

    # A long enough string decodes past what Sqids can encode back.
    it 'names no record for a value that decodes past the largest id' do
      expect(described_class.decode_prefixed_id('cart_AbCdEfGhIjKlMnOpQrStUvWxYz')).to be_nil
      expect(Spree::Cart.find_by_prefix_id('cart_AbCdEfGhIjKlMnOpQrStUvWxYz')).to be_nil
    end

    # The back office's cart search re-encodes the id a reference names.
    it 'lets a search for such a value find nothing' do
      expect(Spree::Cart.ransack(search: 'AbCdEfGhIjKlMnOpQrStUvWxYz').result.to_a).to be_empty
    end
  end

  describe '.decode_prefixed_id (class-level)' do
    let(:product) { spree_products(:shirt) }

    it 'decodes its own prefixed ID' do
      expect(Spree::Product.decode_prefixed_id(product.prefixed_id)).to eq(product.id)
    end

    it "rejects another model's prefixed ID with the same numeric payload" do
      expect(Spree::Variant.decode_prefixed_id(Spree::Product.prefixed_id_for(product.id))).to be_nil
    end
  end

  describe 'prefix registry' do
    it 'gives every model a unique prefix' do
      Rails.application.eager_load!

      prefixed_roots = ActiveRecord::Base.descendants.select do |klass|
        klass < Spree::PrefixedId && !klass.abstract_class? && klass._prefix_id_prefix.present?
      end.map(&:base_class).uniq

      duplicates = prefixed_roots.group_by(&:_prefix_id_prefix).select { |_, classes| classes.many? }

      expect(duplicates.transform_values { |classes| classes.map(&:name).sort }).to eq({})
    end
  end

  describe '.find_by_param' do
    it 'finds by prefixed ID' do
      variant = spree_variants(:large_mug)
      found = Spree::Variant.find_by_param(variant.prefixed_id)
      expect(found).to eq(variant)
    end

    it 'falls back to integer ID' do
      variant = spree_variants(:large_mug)
      found = Spree::Variant.find_by_param(variant.id.to_s)
      expect(found).to eq(variant)
    end

    it 'returns nil for blank param' do
      expect(Spree::Variant.find_by_param(nil)).to be_nil
      expect(Spree::Variant.find_by_param('')).to be_nil
    end
  end
end
