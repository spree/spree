require 'spec_helper'

RSpec.describe Spree::Api::V3::ParamsNormalizer do
  use_record_fixtures

  let(:test_controller_class) do
    Class.new(ActionController::API) do
      include Spree::Api::V3::ParamsNormalizer

      # Expose private methods for testing
      public :resolve_prefixed_ids, :normalize_nested_attributes, :prefixed_id?, :decode_prefixed_id

      def model_class
        Spree::Collection
      end
    end
  end

  let(:controller) { test_controller_class.new }

  describe '#prefixed_id?' do
    it 'returns true for prefixed IDs' do
      expect(controller.prefixed_id?('prod_86Rf07xd4z')).to be true
      expect(controller.prefixed_id?('variant_k5nR8xLq')).to be true
      expect(controller.prefixed_id?('txn_abc123XYZ')).to be true
    end

    it 'returns false for non-prefixed values' do
      expect(controller.prefixed_id?('12345')).to be false
      expect(controller.prefixed_id?(123)).to be false
      expect(controller.prefixed_id?(nil)).to be false
      expect(controller.prefixed_id?('')).to be false
    end
  end

  describe '#decode_prefixed_id' do
    it 'decodes a prefixed ID to an integer' do
      product = spree_products(:shirt)
      decoded = controller.decode_prefixed_id(product.prefixed_id)
      expect(decoded).to eq(product.id)
    end
  end

  describe '#resolve_prefixed_ids' do
    it 'decodes _id params' do
      product = spree_products(:shirt)
      hash = { 'product_id' => product.prefixed_id, 'name' => 'Test' }.with_indifferent_access
      result = controller.resolve_prefixed_ids(hash)

      expect(result['product_id']).to eq(product.id)
      expect(result['name']).to eq('Test')
    end

    it 'decodes _ids array params' do
      category1 = Spree::Category.create!(name: 'Category 1')
      category2 = Spree::Category.create!(name: 'Category 2')
      hash = { 'category_ids' => [category1.prefixed_id, category2.prefixed_id] }.with_indifferent_access
      result = controller.resolve_prefixed_ids(hash)

      expect(result['category_ids']).to eq([category1.id, category2.id])
    end

    it 'recurses into nested hashes' do
      variant = spree_variants(:large_mug)
      hash = { 'line_items' => [{ 'variant_id' => variant.prefixed_id, 'quantity' => 2 }] }.with_indifferent_access
      result = controller.resolve_prefixed_ids(hash)

      expect(result['line_items'][0]['variant_id']).to eq(variant.id)
      expect(result['line_items'][0]['quantity']).to eq(2)
    end

    it 'leaves non-prefixed IDs unchanged' do
      hash = { 'product_id' => 42, 'name' => 'Test' }.with_indifferent_access
      result = controller.resolve_prefixed_ids(hash)

      expect(result['product_id']).to eq(42)
    end

    it 'handles nested hash params' do
      address = spree_addresses(:home)
      hash = { 'ship_address' => { 'id' => address.prefixed_id } }.with_indifferent_access
      # 'id' doesn't end in '_id' so it stays unchanged
      result = controller.resolve_prefixed_ids(hash)
      expect(result['ship_address']['id']).to eq(address.prefixed_id)
    end
  end

  describe '#normalize_nested_attributes' do
    it 'converts flat nested keys to _attributes format' do
      hash = {
        'name' => 'On Sale',
        'rules' => [{ 'type' => 'Spree::CollectionRules::Tag', 'value' => 'sale' }]
      }.with_indifferent_access

      result = controller.normalize_nested_attributes(hash)

      expect(result).not_to have_key('rules')
      expect(result['rules_attributes']).to eq([{ 'type' => 'Spree::CollectionRules::Tag', 'value' => 'sale' }])
      expect(result['name']).to eq('On Sale')
    end

    it 'does not rename keys that already have _attributes suffix' do
      hash = {
        'taxon_rules_attributes' => [{ 'type' => 'Spree::TaxonRule::IncludeTag' }]
      }.with_indifferent_access

      result = controller.normalize_nested_attributes(hash)

      expect(result['taxon_rules_attributes']).to eq([{ 'type' => 'Spree::TaxonRule::IncludeTag' }])
    end

    it 'does not rename keys that are not nested attributes' do
      hash = { 'name' => 'Test', 'position' => 1 }.with_indifferent_access
      result = controller.normalize_nested_attributes(hash)

      expect(result).to eq(hash)
    end
  end

  # The sqid alphabet is shared across models, so `prod_` and `variant_`
  # decode to the same integers. Decoding whatever arrives meant an order
  # asked for a product answered 201 and held a line item for an unrelated
  # variant that happened to carry that number.
  describe 'an id of the wrong kind' do
    let(:order_controller_class) do
      Class.new(ActionController::API) do
        include Spree::Api::V3::ParamsNormalizer

        public :resolve_prefixed_ids

        def model_class
          Spree::Order
        end

        def nested_param_models
          { 'items' => Spree::LineItem }
        end
      end
    end

    let(:order_controller) { order_controller_class.new }

    it 'leaves a product id where a variant belongs, so the lookup refuses it' do
      product = spree_products(:shirt)
      hash = { 'items' => [{ 'variant_id' => product.prefixed_id, 'quantity' => 1 }] }.with_indifferent_access

      result = order_controller.resolve_prefixed_ids(hash)

      expect(result['items'].first['variant_id']).to eq(product.prefixed_id)
    end

    it 'decodes an id of the right kind' do
      variant = spree_variants(:large_mug)
      hash = { 'items' => [{ 'variant_id' => variant.prefixed_id, 'quantity' => 1 }] }.with_indifferent_access

      result = order_controller.resolve_prefixed_ids(hash)

      expect(result['items'].first['variant_id']).to eq(variant.id)
    end

    # `category_ids` names `has_many :categories`, so the singular lookup
    # found nothing and the id went through unchecked.
    context 'inside a plural list' do
      let(:product_controller) do
        Class.new(ActionController::API) do
          include Spree::Api::V3::ParamsNormalizer

          public :resolve_prefixed_ids

          def model_class
            Spree::Product
          end
        end.new
      end

      it 'leaves an id of the wrong kind' do
        product = spree_products(:shirt)
        hash = { 'category_ids' => [product.prefixed_id] }.with_indifferent_access

        result = product_controller.resolve_prefixed_ids(hash)

        expect(result['category_ids']).to eq([product.prefixed_id])
      end

      it 'decodes an id of the right kind' do
        category = Spree::Category.create!(name: 'Category 3')
        hash = { 'category_ids' => [category.prefixed_id] }.with_indifferent_access

        result = product_controller.resolve_prefixed_ids(hash)

        expect(result['category_ids']).to eq([category.id])
      end
    end

    it 'decodes a top-level association id of the right kind' do
      customer = spree_customers(:jane)
      hash = { 'customer_id' => customer.prefixed_id }.with_indifferent_access

      result = order_controller.resolve_prefixed_ids(hash)

      expect(result['customer_id']).to eq(customer.id)
    end
  end
end
