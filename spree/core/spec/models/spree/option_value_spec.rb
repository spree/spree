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
      let!(:variant1) do
        Spree::Variant.create!(
          product: spree_products(:shirt),
          sku: 'SKU-1',
          prices: [{ currency: 'USD', amount: 19.99 }],
          option_values: [option_value]
        )
      end
      let!(:variant2) do
        Spree::Variant.create!(
          product: spree_products(:cap),
          sku: 'SKU-2',
          prices: [{ currency: 'USD', amount: 19.99 }],
          option_values: [option_value]
        )
      end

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
        Spree::Variant.create!(
          sku: 'SKU-3',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product1,
          option_values: [option_value]
        )
        Spree::Variant.create!(
          sku: 'SKU-4',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product2,
          option_values: [option_value]
        )
        Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: product3)
      end

      it 'touches all products associated with the option value' do
        expect { option_value.send(:touch_all_products) }.to change { [product1.reload.updated_at, product2.reload.updated_at, product3.reload.updated_at] }
      end
    end
  end

  describe 'color_code validation' do
    it 'accepts 6- and 8-digit hex colors in any case, or no color' do
      ['#FF0000', '#FF0000AA', '#aabbcc', nil, ''].each do |valid|
        option_value = Spree::OptionValue.new(
          option_type: Spree::OptionType.create!(name: "option-type-#{SecureRandom.hex(3)}", label: "Option Type #{SecureRandom.hex(3)}"),
          name: "option-value-#{SecureRandom.hex(3)}",
          label: "Option Value #{SecureRandom.hex(3)}",
          color_code: valid
        )
        expect(option_value).to be_valid, "Expected #{valid.inspect} to be valid"
      end
    end

    it 'rejects invalid hex colors' do
      %w[FF0000 #FFF #GGGGGG red #FF00].each do |invalid|
        option_value = Spree::OptionValue.new(
          option_type: Spree::OptionType.create!(name: "option-type-#{SecureRandom.hex(3)}", label: "Option Type #{SecureRandom.hex(3)}"),
          name: "option-value-#{SecureRandom.hex(3)}",
          label: "Option Value #{SecureRandom.hex(3)}",
          color_code: invalid
        )
        expect(option_value).not_to be_valid, "Expected #{invalid.inspect} to be invalid"
        expect(option_value.errors[:color_code]).to be_present
      end
    end
  end

  describe 'translations' do
    let!(:option_value) do
      Spree::OptionValue.create!(
        option_type: Spree::OptionType.create!(name: 'option-type-6', label: 'Option Type 6'),
        name: 'red',
        label: 'Red'
      )
    end

    before do
      Mobility.with_locale(:pl) do
        option_value.update!(label: 'Czerwony')
      end
    end

    describe '#label' do
      it 'returns the translated label for the current locale' do
        expect(option_value.label).to eq('Red')
      end

      it 'returns the translated label for a different locale' do
        Mobility.with_locale(:pl) do
          expect(option_value.label).to eq('Czerwony')
        end
      end

      it 'sets the translated label' do
        Mobility.with_locale(:pl) do
          option_value.label = 'Nowy Czerwony'
          option_value.save!
          expect(option_value.label).to eq('Nowy Czerwony')
        end
      end
    end
  end
end
