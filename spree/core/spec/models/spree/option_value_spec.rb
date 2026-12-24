require 'spec_helper'

describe Spree::OptionValue, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::OptionValue.new(option_type: Spree::OptionType.create!(name: 'fabric', label: 'Fabric'), name: 'linen', label: 'Linen') }

  it_behaves_like 'metadata'

  describe 'callbacks' do
    describe '#normalize_name' do
      let!(:option_value) do
        Spree::OptionValue.new(
          option_type: Spree::OptionType.create!(name: 'option-type-1', label: 'Option Type 1'),
          label: 'Option Value 1',
          name: 'Red Color'
        )
      end

      it 'should parameterize the name' do
        option_value.name = 'Red Color'
        option_value.valid?
        expect(option_value.name).to eq('red-color')
      end
    end

    describe '#touch_all_variants' do
      let!(:option_value) do
        Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-2', label: 'Option Type 2'),
          name: 'option-value-2',
          label: 'Option Value 2'
        )
      end
      let!(:variant1) { create_variant(product: spree_products(:shirt), sku: 'SKU-1', option_values: [option_value]) }
      let!(:variant2) { create_variant(product: spree_products(:cap), sku: 'SKU-2', option_values: [option_value]) }

      it 'touches all variants associated with the option value' do
        travel 1.day do
          expect { option_value.send(:touch_all_variants) }.to change { [variant1.reload.updated_at, variant2.reload.updated_at] }
        end
      end
    end

    describe '#touch_all_products' do
      let!(:option_value) do
        Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-3', label: 'Option Type 3'),
          name: 'option-value-3',
          label: 'Option Value 3'
        )
      end
      let!(:product1) { spree_products(:shirt) }
      let!(:product2) { spree_products(:cap) }
      let!(:product3) { spree_products(:belt) }

      before do
        create_variant(sku: 'SKU-3', product: product1, option_values: [option_value])
        create_variant(sku: 'SKU-4', product: product2, option_values: [option_value])
        create_variant(sku: 'SKU-5', product: product3)
      end

      it 'touches all products associated with the option value' do
        expect { option_value.send(:touch_all_products) }.to change { [product1.reload.updated_at, product2.reload.updated_at, product3.reload.updated_at] }
      end
    end
  end
end
