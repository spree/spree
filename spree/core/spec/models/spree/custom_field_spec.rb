require 'spec_helper'

RSpec.describe Spree::CustomField, type: :model do
  use_record_fixtures

  context 'Callbacks' do
    it 'sets the type from the custom_field definition' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_1',
        label: 'Custom Field',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText'
      )
      custom_field = Spree::CustomField.create!(
        resource: spree_products(:shirt),
        value: 'test_value',
        custom_field_definition: custom_field_definition,
        type: nil
      )
      expect(custom_field.type).to eq('Spree::CustomFields::ShortText')
    end
  end

  context 'Validations' do
    it 'validates the type must match the custom_field definition' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_2',
        label: 'Custom Field',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText'
      )
      custom_field = Spree::CustomField.new(
        resource: spree_products(:shirt),
        value: 'test_value',
        custom_field_definition: custom_field_definition,
        type: 'Spree::CustomFields::LongText'
      )
      expect(custom_field.valid?).to be false
    end
  end

  describe 'typed subclass' do
    let(:product) { spree_products(:shirt) }
    let(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Number',
        key: 'priority',
        label: 'Priority'
      )
    end

    it 'builds the definition type when the row is built from its definition' do
      custom_field = product.custom_fields.find_or_initialize_by(custom_field_definition_id: definition.id)

      expect(custom_field).to be_a(Spree::CustomFields::Number)
    end

    it 'builds the typed class from a prefixed definition id' do
      custom_field = product.custom_fields.build(custom_field_definition_id: definition.prefixed_id)

      expect(custom_field).to be_a(Spree::CustomFields::Number)
    end

    it 'applies the type validations on the first write' do
      expect { product.set_custom_field(definition, 'abc') }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe 'validation rules' do
    let(:product) { spree_products(:shirt) }
    let(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        validations: { max: 5 }
      )
    end

    it 'checks a value when it is written' do
      expect { product.set_custom_field(definition, 'too long') }.to raise_error(ActiveRecord::RecordInvalid, /too long/)
    end

    it 'leaves a stored value readable after a rule tightens, and checks it again when rewritten' do
      custom_field = product.set_custom_field(definition, 'short')
      definition.update!(validations: { max: 2 })
      custom_field.reload

      expect(custom_field).to be_valid
      custom_field.value = 'other'
      expect(custom_field).not_to be_valid
    end

    it 'leaves required to the forms: a blank value removes the field' do
      definition.update!(validations: { required: true })
      product.set_custom_field(definition, 'abc')

      expect(product.set_custom_field(definition, '')).to be_nil
      expect(product.custom_fields.count).to eq(0)
    end
  end

  context 'Scopes' do
    describe '.with_key' do
      it 'returns the custom_fields with the given key' do
        custom_field_definition = Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          namespace: 'custom',
          key: 'foo'
        )
        custom_field = Spree::CustomField.create!(
          resource: spree_products(:shirt),
          value: 'test_value',
          type: 'Spree::CustomFields::ShortText',
          custom_field_definition: custom_field_definition
        )
        other_definition = Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          namespace: 'custom',
          key: 'bar'
        )
        Spree::CustomField.create!(
          resource: spree_products(:cap),
          value: 'test_value',
          type: 'Spree::CustomFields::ShortText',
          custom_field_definition: other_definition
        )
        expect(described_class.with_key('custom', 'foo').ids).to contain_exactly(custom_field.id)
      end
    end
  end

  describe '#csv_value' do
    context 'for base CustomField' do
      it 'returns the value as string' do
        custom_field = Spree::CustomField.new(
          resource: spree_products(:shirt),
          custom_field_definition: Spree::CustomFieldDefinition.create!(namespace: 'custom', key: 'custom_field_7', label: 'Custom Field',
                                                                        field_type: 'Spree::CustomFields::ShortText',
                                                                        resource_type: 'Spree::Product', storefront_visible: true),
          type: 'Spree::CustomFields::ShortText',
          value: 'Test Value'
        )
        expect(custom_field.csv_value).to eq('Test Value')
      end
    end

    context 'for Boolean custom_field' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: 'custom_field_8',
          label: 'Custom Field',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Boolean'
        )
      end

      it 'returns Yes for true values' do
        custom_field = Spree::CustomFields::Boolean.new(custom_field_definition: custom_field_definition, value: 'true')
        expect(custom_field.csv_value).to eq(I18n.t('spree.say_yes'))
      end

      it 'returns No for false values' do
        custom_field = Spree::CustomFields::Boolean.new(custom_field_definition: custom_field_definition, value: 'false')
        expect(custom_field.csv_value).to eq(I18n.t('spree.say_no'))
      end
    end

    context 'for Number custom_field' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: 'custom_field_9',
          label: 'Custom Field',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Number'
        )
      end

      it 'returns the number as string' do
        custom_field = Spree::CustomFields::Number.new(custom_field_definition: custom_field_definition, value: '123.45')
        expect(custom_field.csv_value).to eq('123.45')
      end
    end

    context 'for Json custom_field' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: 'custom_field_10',
          label: 'Custom Field',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::Json'
        )
      end

      it 'returns the JSON string' do
        custom_field = Spree::CustomFields::Json.new(custom_field_definition: custom_field_definition, value: '{"key": "value"}')
        expect(custom_field.csv_value).to eq('{"key": "value"}')
      end
    end

    context 'for RichText custom_field' do
      let(:custom_field_definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: 'custom_field_11',
          label: 'Custom Field',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::RichText'
        )
      end

      it 'returns plain text without HTML tags' do
        custom_field = Spree::CustomFields::RichText.new(custom_field_definition: custom_field_definition)
        custom_field.value = '<p>Rich <strong>text</strong> content</p>'
        expect(custom_field.csv_value).to eq('Rich text content')
      end
    end
  end

  describe 'resource type validation' do
    let(:product) { spree_products(:shirt) }

    it 'rejects a definition belonging to another resource type' do
      variant_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Variant',
        key: 'variant_custom',
        label: 'Variant Custom Field'
      )
      custom_field = Spree::CustomField.new(
        value: 'test_value',
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: variant_definition
      )

      expect(custom_field).not_to be_valid
      expect(custom_field.errors[:resource_type]).to be_present
    end

    it 'accepts a definition naming an STI subclass of the resource' do
      # An STI row stores its base class in the polymorphic column while the
      # definition names the subclass, so the two still have to match up.
      subclass = Class.new(Spree::Variant) do
        def self.name = 'Spree::TestVariantSubclass'
      end
      stub_const('Spree::TestVariantSubclass', subclass)
      allow(Spree::CustomFieldDefinition).to receive(:available_resources).
        and_return(Spree::CustomFieldDefinition.available_resources + [subclass])

      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::TestVariantSubclass',
        key: 'sti_key'
      )
      custom_field = Spree::CustomField.new(
        resource: spree_products(:shirt),
        type: 'Spree::CustomFields::ShortText',
        custom_field_definition: definition,
        value: 'x'
      )
      custom_field.resource_type = 'Spree::Variant'

      custom_field.valid?
      expect(custom_field.errors[:resource_type]).to be_empty
    end
  end

  # The last gate every write path passes through. `custom_fields=` resolves
  # the definition through the store, but Rails' own nested-attributes writer
  # assigns the id straight onto the row and reaches nothing else.
  describe 'store agreement validation' do
    let(:product) { spree_products(:shirt) }

    it 'rejects a definition owned by another store' do
      foreign = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_14',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: spree_stores(:other),
        resource_type: 'Spree::Product'
      )
      custom_field = Spree::CustomField.new(
        value: 'test_value',
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: foreign
      )

      expect(custom_field).not_to be_valid
      expect(custom_field.errors[:custom_field_definition]).to include('must belong to the same store')
    end

    it 'accepts a definition owned by the resource store' do
      own = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_15',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: product.store,
        resource_type: 'Spree::Product'
      )
      custom_field = Spree::CustomField.new(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: own,
        value: 'x'
      )

      expect(custom_field).to be_valid
    end

    it 'refuses one assigned through nested attributes' do
      foreign = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_16',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: spree_stores(:other),
        resource_type: 'Spree::Product'
      )

      product.custom_fields_attributes = [{ custom_field_definition_id: foreign.id, value: 'x' }]

      expect(product).not_to be_valid
    end

    it 'refuses a foreign definition on a variant, which belongs to its product store' do
      variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      foreign = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: spree_stores(:other),
        resource_type: 'Spree::Variant',
        key: 'vk'
      )
      custom_field = Spree::CustomField.new(
        type: 'Spree::CustomFields::ShortText',
        resource: variant,
        custom_field_definition: foreign,
        value: 'x'
      )

      expect(custom_field).not_to be_valid
      expect(custom_field.errors[:custom_field_definition]).to include('must belong to the same store')
    end

    # A customer the upgrade step has not given a store yet has nothing to
    # compare against — the definition was resolved within one already.
    it 'leaves a resource without a store of its own alone' do
      customer = spree_customers(:jane)
      customer.update_column(:store_id, nil)
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: Spree.customer_class.name,
        key: 'user_preference',
        label: 'User Preference',
        store: spree_stores(:other)
      )
      custom_field = Spree::CustomField.new(
        type: 'Spree::CustomFields::ShortText',
        resource: customer,
        custom_field_definition: definition,
        value: 'x'
      )

      expect(custom_field).to be_valid
    end
  end

  describe 'translations' do
    let(:store) { @default_store }
    let(:product) { spree_products(:shirt) }
    let(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        store: store
      )
    end
    let(:custom_field) { product.set_custom_field(definition, 'Machine wash') }

    before do
      store.default_market.update!(supported_locales: 'en,de,fr')
      store.reload
      allow(Spree::Current).to receive(:store).and_return(store)
    end

    it 'reads the translation in its language and the default-language value everywhere else' do
      custom_field.upsert_translations('de' => { 'value' => 'Maschinenwäsche' })
      custom_field.reload

      expect(custom_field.value).to eq('Machine wash')
      expect(Mobility.with_locale(:de) { custom_field.value }).to eq('Maschinenwäsche')
      expect(Mobility.with_locale(:fr) { custom_field.value }).to eq('Machine wash')
      expect(custom_field[:value]).to eq('Machine wash')
    end

    # A shopper's storefront sends its own locale with every write.
    it 'stores a plain write as the default-language value, whatever the locale' do
      product
      Mobility.with_locale(:fr) { product.set_custom_field(definition, 'Lavage en machine') }

      written = product.custom_fields.reload.first
      expect(written[:value]).to eq('Lavage en machine')
      expect(written.translations).to be_empty
    end

    it 'checks a plain write against the rules under any locale' do
      definition.update!(validations: { max: 5 })
      custom_field = product.set_custom_field(definition, 'Short')

      Mobility.with_locale(:fr) { custom_field.value = 'Much too long' }

      expect(Mobility.with_locale(:fr) { custom_field.valid? }).to be(false)
      expect(custom_field.errors.details[:value]).to include(a_hash_including(error: :too_long))
    end

    # The value read in the request's language may be a translation, which is not what is being written.
    it 'checks a plain write, not the translation the request language reads' do
      definition.update!(validations: { max: 20 })
      custom_field.upsert_translations('fr' => { 'value' => 'Court' })

      Mobility.with_locale(:fr) do
        custom_field.value = 'Far too long to be a care label'
        expect(custom_field).not_to be_valid
        expect(custom_field.errors.details[:value]).to include(a_hash_including(error: :too_long))
      end
    end

    it 'takes a plain write while an older translation breaks a rule set since' do
      custom_field.upsert_translations('fr' => { 'value' => 'Lavage en machine à trente degrés' })
      definition.update!(validations: { max: 20 })

      expect(Mobility.with_locale(:fr) { custom_field.reload.update(value: 'Hand wash') }).to be(true)
      expect(custom_field.reload[:value]).to eq('Hand wash')
    end

    it 'holds a translation to the rules of its definition' do
      definition.update!(validations: { max: 12 })

      expect { custom_field.upsert_translations('de' => { 'value' => 'Maschinenwäsche bei 30 Grad' }) }.
        to raise_error(ActiveRecord::RecordInvalid, /too long/)
      expect(custom_field.reload.translations).to be_empty
    end

    it 'removes a translation written as nil' do
      custom_field.upsert_translations('de' => { 'value' => 'Maschinenwäsche' })
      custom_field.upsert_translations('de' => { 'value' => nil })

      expect(Mobility.with_locale(:de) { custom_field.reload.value(fallback: false) }).to be_nil
      expect(custom_field.value).to eq('Machine wash')
    end

    it 'touches the record the value is on, so its caches expire' do
      custom_field
      product.update_column(:updated_at, 1.day.ago)

      custom_field.upsert_translations('de' => { 'value' => 'Maschinenwäsche' })

      expect(product.reload.updated_at).to be > 1.minute.ago
    end

    it 'sanitizes a rich text translation and leaves plain text as written' do
      rich = product.set_custom_field(Spree::CustomFieldDefinition.create!(
                                        namespace: 'custom',
                                        resource_type: 'Spree::Product',
                                        storefront_visible: true,
                                        field_type: 'Spree::CustomFields::RichText',
                                        key: 'content',
                                        label: 'Content',
                                        store: store
                                      ), '<p>Care</p>')
      rich.upsert_translations('de' => { 'value' => '<p>Pflege</p><script>alert(1)</script>' })
      custom_field.upsert_translations('de' => { 'value' => ' 30 °C < 40 °C ' })

      Mobility.with_locale(:de) do
        expect(rich.reload.value).to eq('<p>Pflege</p>')
        expect(custom_field.reload.value).to eq('30 °C < 40 °C')
      end
    end

    it 'refuses a translation for a value that is not text' do
      number = product.set_custom_field(Spree::CustomFieldDefinition.create!(
                                          namespace: 'custom',
                                          resource_type: 'Spree::Product',
                                          storefront_visible: true,
                                          field_type: 'Spree::CustomFields::Number',
                                          key: 'priority',
                                          label: 'Priority',
                                          store: store
                                        ), '5')

      expect { number.upsert_translations('de' => { 'value' => '6' }) }.
        to raise_error(ActiveRecord::RecordInvalid, /Priority cannot be translated/)
    end

    it 'reads a value that is not text without looking a translation up' do
      number = product.set_custom_field(Spree::CustomFieldDefinition.create!(
                                          namespace: 'custom',
                                          resource_type: 'Spree::Product',
                                          storefront_visible: true,
                                          field_type: 'Spree::CustomFields::Number',
                                          key: 'priority',
                                          label: 'Priority',
                                          store: store
                                        ), '5').reload

      expect(Mobility.with_locale(:de) { number.value }).to eq('5')
      expect(number.association(:translations)).not_to be_loaded
    end

    # Such a row is an instance of the base class until it is read again.
    it 'translates a row built before its type was known, by the rules of its type' do
      built = described_class.new
      built.assign_attributes(resource: product, custom_field_definition: Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::RichText',
        key: 'content',
        label: 'Content',
        store: store
      ),
                              value: '<p>Care</p>')
      built.save!

      built.upsert_translations('de' => { 'value' => '<p>Pflege</p><script>alert(1)</script>' })

      expect(Mobility.with_locale(:de) { described_class.find(built.id).value }).to eq('<p>Pflege</p>')
    end

    # The cart-to-order copy, filters and sorting read the column in every language.
    it 'queries the column, whatever the locale' do
      custom_field.upsert_translations('fr' => { 'value' => 'Lavage en machine' })

      Mobility.with_locale(:fr) do
        expect(described_class.where(id: custom_field.id).pluck(:value)).to eq(['Machine wash'])
        expect(described_class.where(value: 'Machine wash')).to include(custom_field)
      end
    end

    it 'deletes its translations with it, a translation saved since it was read included' do
      stale = described_class.find(custom_field.id)
      stale.translations.load
      custom_field.upsert_translations('de' => { 'value' => 'Wolle' })

      stale.destroy!

      expect(Spree::CustomField::Translation.where(spree_custom_field_id: custom_field.id)).to be_empty
    end

    # Erasing a customer deletes their values while staff may be translating one.
    it 'refuses a translation of a value deleted meanwhile, leaving no row behind' do
      described_class.where(id: custom_field.id).delete_all_with_translations

      expect { custom_field.upsert_translations('de' => { 'value' => 'Wolle' }) }.to raise_error(ActiveRecord::RecordNotFound)
      expect(Spree::CustomField::Translation.where(spree_custom_field_id: custom_field.id)).to be_empty
    end

    it 'is translated by whoever may update the record it is on, and reads as gone once that record is' do
      expect(custom_field.translation_owner).to eq(product)

      product.delete
      batch = Spree::Translations::Batch.new(
        [{ resource_type: 'custom_field', resource_id: custom_field.prefixed_id, values: { 'de' => { 'value' => 'x' } } }], store: store
      )

      expect(batch.required_scopes).to be_empty
      expect { batch.process! }.to raise_error(Spree::Translations::Batch::EntryError, /Resource not found/)
    end

    it 'is written with the permission of the record it is on' do
      note = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: store,
        resource_type: 'Spree::TaxRate',
        key: 'note'
      )
      tax_note = Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 1'),
        name: 'Tax Rate 1',
        country_code: 'US',
        amount: 0.1
      ).set_custom_field(note, 'Hi')

      expect(custom_field.translation_write_permission).to eq('write_products')
      expect(tax_note.translation_write_permission).to eq('write_settings')
    end

    it 'finds values through the store of their definition' do
      other_store = spree_stores(:other)
      foreign = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      ).set_custom_field(Spree::CustomFieldDefinition.create!(
                           namespace: 'custom',
                           key: 'custom_field_25',
                           label: 'Custom Field',
                           field_type: 'Spree::CustomFields::ShortText',
                           resource_type: 'Spree::Product',
                           storefront_visible: true,
                           store: other_store
                         ), 'x')

      expect(described_class.for_store(store)).to include(custom_field)
      expect(described_class.for_store(store)).not_to include(foreign)
    end

    it 'lists the text shoppers see on a record for its translation editor' do
      hidden = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        field_type: 'Spree::CustomFields::LongText',
        key: 'description',
        label: 'Description',
        storefront_visible: false,
        store: store
      )
      product.set_custom_field(hidden, 'Internal note')
      product.set_custom_field(Spree::CustomFieldDefinition.create!(
                                 namespace: 'custom',
                                 resource_type: 'Spree::Product',
                                 storefront_visible: true,
                                 field_type: 'Spree::CustomFields::Number',
                                 key: 'priority',
                                 label: 'Priority',
                                 store: store
                               ), '5')

      expect(product.translatable_custom_fields).to contain_exactly(custom_field)
    end
  end

  describe 'deprecated definition writer' do
    it 'assigns through metafield_definition=' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_28',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true
      )
      custom_field = Spree::CustomField.new
      expect(Spree::Deprecation).to receive(:warn).with(/metafield_definition= is deprecated/)
      custom_field.metafield_definition = definition

      expect(custom_field.custom_field_definition).to eq(definition)
    end
  end
end
