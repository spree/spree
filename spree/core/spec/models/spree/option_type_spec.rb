require 'spec_helper'

describe Spree::OptionType, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::OptionType.new(name: 'fabric', label: 'Fabric') }

  it_behaves_like 'metadata'

  describe 'callbacks' do
    describe '#normalize_name' do
      let!(:option_type) { Spree::OptionType.new(label: 'Option Type 1', name: 'Shirt Size') }

      it 'should parameterize the name' do
        option_type.name = 'Shirt Size'
        option_type.save!
        expect(option_type.name).to eq('shirt-size')
      end
    end
  end

  describe 'translations' do
    let!(:option_type) { Spree::OptionType.create!(name: 'size', label: 'Size') }

    before do
      Mobility.with_locale(:pl) do
        option_type.update!(label: 'Rozmiar')
      end
    end

    describe '#label' do
      it 'returns the translated label for the current locale' do
        expect(option_type.label).to eq('Size')
      end

      it 'returns the translated label for a different locale' do
        Mobility.with_locale(:pl) do
          expect(option_type.label).to eq('Rozmiar')
        end
      end

      it 'sets the translated label' do
        Mobility.with_locale(:pl) do
          option_type.label = 'Nowy Rozmiar'
          option_type.save!
          expect(option_type.label).to eq('Nowy Rozmiar')
        end
      end
    end

    context 'with always_use_translations enabled' do
      before do
        Spree::Config.always_use_translations = true
      end

      after do
        Spree::Config.always_use_translations = false
        I18n.locale = :en
      end

      it 'creates option type with normalized label without NotNullViolation' do
        I18n.locale = :en
        option_type = Spree::OptionType.create!(name: 'weight', label: '  Weight  ')
        expect(option_type.label).to eq('Weight')
        expect(option_type.persisted?).to be true
      end

      it 'normalizes translated labels across locales' do
        I18n.locale = :en
        option_type = Spree::OptionType.create!(name: 'material', label: 'Material')

        I18n.locale = :de
        option_type.label = '  Material German  '
        option_type.save!

        expect(option_type.label).to eq('Material German')

        I18n.locale = :en
        expect(option_type.label).to eq('Material')
      end
    end
  end

  describe 'kind' do
    it 'validates inclusion in KINDS' do
      option_type = Spree::OptionType.new(name: 'option-type-5', label: 'Option Type 5', kind: 'invalid')
      expect(option_type).not_to be_valid
      expect(option_type.errors[:kind]).to include('is not included in the list')
    end

    it 'allows dropdown, color_swatch, and buttons' do
      %w[dropdown color_swatch buttons].each do |kind|
        option_type = Spree::OptionType.new(
          name: "option-type-#{SecureRandom.hex(3)}",
          label: "Option Type #{SecureRandom.hex(3)}",
          kind: kind
        )
        expect(option_type).to be_valid
      end
    end
  end

  describe '#color_swatch?' do
    it 'returns true when kind is color_swatch' do
      option_type = Spree::OptionType.new(name: 'option-type-7', label: 'Option Type 7', kind: 'color_swatch')
      expect(option_type.color_swatch?).to be true
    end

    it 'returns false when kind is dropdown' do
      option_type = Spree::OptionType.new(name: 'option-type-8', label: 'Option Type 8', kind: 'dropdown')
      expect(option_type.color_swatch?).to be false
    end
  end

  context 'touching' do
    let(:option_type) { Spree::OptionType.create!(name: 'option-type-9', label: 'Option Type 9') }
    let(:product) { spree_products(:shirt) }
    let!(:product_option_type) { Spree::ProductOptionType.create!(option_type: option_type, product: product) }

    before do
      product.update_column(:updated_at, 1.day.ago)
    end

    it 'touches a product on touch' do
      expect { option_type.touch }.to change { product.reload.updated_at }
    end

    it 'touches a product on update' do
      expect { option_type.update!(label: 'New Label') }.to change { product.reload.updated_at }
    end
  end

  describe '#option_values=' do
    context 'on a new option type' do
      it 'persists option values when the parent is saved' do
        option_type = Spree::OptionType.new(name: 'option-type-10', label: 'Option Type 10')
        option_type.option_values = [{ name: 'red', label: 'Red' }]

        # Children mutate the in-memory association and ride the parent's
        # save via `autosave: true` — no DB hits until `save!`.
        expect(option_type.option_values.first).not_to be_persisted
        option_type.save!
        expect(option_type.option_values.pluck(:name)).to eq(['red'])
      end
    end

    context 'on a persisted option type' do
      let!(:option_type) { Spree::OptionType.create!(name: 'option-type-11', label: 'Option Type 11') }
      let!(:red) { Spree::OptionValue.create!(option_type: option_type, name: 'red', label: 'Red', position: 1) }
      let!(:blue) { Spree::OptionValue.create!(option_type: option_type, name: 'blue', label: 'Blue', position: 2) }

      it 'updates existing values matched by id on save' do
        option_type.option_values = [{ id: red.prefixed_id, label: 'Bright Red' }]
        option_type.save!
        expect(red.reload.label).to eq('Bright Red')
      end

      it 'renames a value when name is sent with its id (id-based matching)' do
        option_type.option_values = [{ id: red.prefixed_id, name: 'crimson', label: 'Crimson' }]
        option_type.save!
        expect(red.reload.name).to eq('crimson')
      end

      it 'creates new values when id is absent' do
        option_type.option_values = [
          { id: red.prefixed_id, name: 'red', label: 'Red' },
          { id: blue.prefixed_id, name: 'blue', label: 'Blue' },
          { name: 'green', label: 'Green' }
        ]
        option_type.save!
        expect(option_type.reload.option_values.pluck(:name)).to match_array(%w[red blue green])
      end

      it 'destroys values not referenced in the payload' do
        option_type.option_values = [{ id: red.prefixed_id, name: 'red', label: 'Red' }]
        option_type.save!
        expect(option_type.reload.option_values.pluck(:name)).to eq(['red'])
        expect { blue.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end

      it 'destroys all values when given an empty array' do
        option_type.option_values = []
        option_type.save!
        expect(option_type.reload.option_values).to be_empty
      end

      # Sellers add values all day, and a value missing from a list loaded
      # earlier would otherwise come off every variant using it.
      it 'refuses to remove a value a variant uses' do
        spree_variants(:large_mug).option_values << blue

        option_type.option_values = [{ id: red.prefixed_id, name: 'red', label: 'Red' }]

        expect(option_type.save).to be(false)
        expect(option_type.errors[:option_values]).to eq(['cannot drop Blue: variants use them. Rename a value instead of removing it'])
        expect(blue.reload).to be_persisted
      end

      it 'refuses an empty list while a variant uses a value' do
        spree_variants(:large_mug).option_values << red

        option_type.option_values = []

        expect(option_type.save).to be(false)
      end

      it 'removes a value only a deleted variant used' do
        variant = spree_variants(:large_mug)
        variant.option_values << blue
        variant.destroy!

        option_type.option_values = [{ id: red.prefixed_id, name: 'red', label: 'Red' }]

        expect(option_type.save).to be(true)
      end

      it 'leaves values untouched when the writer is not called' do
        option_type.update!(label: 'Updated')
        expect(option_type.reload.option_values.pluck(:name)).to match_array(%w[red blue])
      end

      it 'returns false from save and surfaces validation errors when option values are invalid' do
        option_type.option_values = [{ name: '', label: '' }]
        expect(option_type.save).to be false
        # Rails autosave surfaces nested errors as `option_values.<attr>`.
        expect(option_type.errors.attribute_names.map(&:to_s)).to include('option_values.name')
        # Existing rows must not be touched when the parent save fails.
        expect(option_type.reload.option_values.pluck(:name)).to match_array(%w[red blue])
      end
    end
  end

  # The pre-6.0 name stays callable for one release. It is a plain method, not
  # an alias_attribute — Mobility owns `label` — so it reads and writes on an
  # instance only.
  describe 'the deprecated presentation reader' do
    let(:option_type) { Spree::OptionType.create!(name: 'option-type-12', label: 'Size') }

    it 'reads the label' do
      expect(Spree::Deprecation).to receive(:warn).with(/presentation is deprecated/)

      expect(option_type.presentation).to eq('Size')
    end

    it 'writes the label' do
      expect(Spree::Deprecation).to receive(:warn).with(/presentation= is deprecated/)

      option_type.presentation = 'Waist'
      expect(option_type.label).to eq('Waist')
    end
  end

  # Option types are store-owned; a product must not pick up another store's.
  describe 'attaching to a product' do
    let(:product) { spree_products(:shirt) }

    it "refuses another store's option type" do
      foreign = Spree::OptionType.create!(name: 'option-type-13', label: 'Option Type 13', store: spree_stores(:other))

      expect(Spree::ProductOptionType.new(product: product, option_type: foreign)).not_to be_valid
    end

    it "accepts the product's own store's option type" do
      own = Spree::OptionType.create!(name: 'option-type-14', label: 'Option Type 14', store: product.store)

      expect(Spree::ProductOptionType.new(product: product, option_type: own)).to be_valid
    end
  end

  describe '.with_seller_additions' do
    let(:seller) { spree_sellers(:newcomer) }
    let!(:staff_type) { Spree::OptionType.create!(name: 'option-type-15', label: 'Option Type 15') }
    let!(:seller_type) { Spree::OptionType.create!(name: 'option-type-16', label: 'Option Type 16', added_by_seller: seller) }
    let!(:type_with_seller_value) do
      Spree::OptionType.create!(
        name: 'option-type-17',
        label: 'Option Type 17'
      ).tap do |type|
        Spree::OptionValue.create!(
          name: 'option-value-3',
          label: 'Option Value 3',
          option_type: type,
          added_by_seller: seller
        )
      end
    end

    it 'matches a type a seller added or that holds a value a seller added' do
      expect(described_class.with_seller_additions(true)).to contain_exactly(seller_type, type_with_seller_value)
      expect(described_class.with_seller_additions(false)).to include(staff_type)
      expect(described_class.with_seller_additions(false)).not_to include(seller_type, type_with_seller_value)
    end

    it 'is not a filter a seller or a storefront can run' do
      expect(described_class.ransackable_scopes(:seller)).not_to include('with_seller_additions')
      expect(described_class.ransackable_attributes(:store)).not_to include('added_by_seller_id')
    end
  end

  describe '.unknown_options' do
    let(:store) { spree_stores(:other) }
    let!(:size) { Spree::OptionType.create!(store: store, name: 'size', label: 'Size') }

    before { Spree::OptionValue.create!(option_type: size, name: 'small', label: 'Small') }

    it 'matches names the way a variant writer does' do
      expect(described_class.unknown_options(store, [%w[Size Small]])).to be_empty
    end

    it 'names an option type the store does not have' do
      expect(described_class.unknown_options(store, [%w[Material Plastic]])).
        to eq([{ name: 'Material', value: 'Plastic', option_type: nil }])
    end

    it 'names a value the option type does not have' do
      expect(described_class.unknown_options(store, [%w[Size Enormous]])).
        to eq([{ name: 'Size', value: 'Enormous', option_type: size }])
    end

    it "does not offer another store's option types" do
      expect(described_class.unknown_options(Spree::Store.create!(
                                               name: 'Other Store 1',
                                               code: 'other-1',
                                               url: 'other1.example.com',
                                               mail_from_address: 'no-reply@example.com',
                                               default_currency: 'USD',
                                               supported_currencies: 'USD,EUR,GBP'
                                             ), [%w[Size Small]]).first[:option_type]).to be_nil
    end
  end
end
