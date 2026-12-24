require 'spec_helper'

RSpec.describe Spree::CustomFieldDefinition, type: :model do
  use_record_fixtures

  def choice_field(**attributes)
    Spree::CustomFieldDefinition.new(
      namespace: 'custom',
      key: 'zone',
      label: 'Zone',
      field_type: 'Spree::CustomFields::Choice',
      resource_type: 'Spree::Product',
      storefront_visible: true,
      validations: {
        choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }]
      },
      **attributes
    )
  end

  let(:custom_field_definition) do
    Spree::CustomFieldDefinition.new(
      namespace: 'custom',
      key: 'custom_field_1',
      label: 'Custom Field',
      field_type: 'Spree::CustomFields::ShortText',
      resource_type: 'Spree::Product',
      storefront_visible: true
    )
  end

  describe 'scopes' do
    let!(:visible_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_2',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true
      )
    end
    let!(:admin_only_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_3',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: false
      )
    end
    let!(:product_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_4',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product'
      )
    end
    let!(:variant_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Variant',
        key: 'variant_custom',
        label: 'Variant Custom Field'
      )
    end
    let!(:searchable_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        searchable: true,
        key: 'searchable_field'
      )
    end
    let!(:sortable_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        sortable: true,
        key: 'sortable_field'
      )
    end

    describe '.storefront_visible' do
      it 'returns only definitions exposed to the storefront' do
        expect(described_class.storefront_visible).to include(visible_definition)
        expect(described_class.storefront_visible).not_to include(admin_only_definition)
      end
    end

    describe '.admin_only' do
      it 'returns only definitions hidden from the storefront' do
        expect(described_class.admin_only).to include(admin_only_definition)
        expect(described_class.admin_only).not_to include(visible_definition)
      end
    end

    describe '.for_resource_type' do
      it 'returns definitions for specific resource type' do
        expect(described_class.for_resource_type('Spree::Product')).to include(product_definition)
        expect(described_class.for_resource_type('Spree::Product')).not_to include(variant_definition)

        expect(described_class.for_resource_type('Spree::Variant')).to include(variant_definition)
        expect(described_class.for_resource_type('Spree::Variant')).not_to include(product_definition)
      end
    end

    describe '.searchable' do
      it 'returns only searchable definitions' do
        expect(described_class.searchable).to include(searchable_definition)
        expect(described_class.searchable).not_to include(product_definition)
      end
    end

    describe '.sortable' do
      it 'returns only sortable definitions' do
        expect(described_class.sortable).to include(sortable_definition)
        expect(described_class.sortable).not_to include(product_definition)
      end
    end
  end

  describe 'collection_condition validation' do
    it 'allows product text, number and boolean fields' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Number',
               key: 'priority',
               label: 'Priority',
               collection_condition: true
             )).to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Boolean',
               key: 'featured',
               label: 'Featured',
               collection_condition: true
             )).to be_valid
    end

    it 'refuses other field types and resources' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Json',
               key: 'metadata',
               label: 'Metadata',
               collection_condition: true
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               key: 'custom_field_11',
               label: 'Custom Field',
               field_type: 'Spree::CustomFields::ShortText',
               storefront_visible: true,
               resource_type: 'Spree::Customer',
               collection_condition: true
             )).not_to be_valid
    end
  end

  describe 'searchable / sortable validations' do
    it 'allows searchable on short_text' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        searchable: true
      )
      expect(definition).to be_valid
    end

    it 'allows searchable on long_text' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::LongText',
        key: 'description',
        label: 'Description',
        searchable: true
      )
      expect(definition).to be_valid
    end

    it 'rejects searchable on rich_text' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::RichText',
        key: 'content',
        label: 'Content',
        searchable: true
      )
      expect(definition).not_to be_valid
      expect(definition.errors[:searchable].first).to include('short text', 'long text', 'number')
    end

    it 'rejects searchable on boolean' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Boolean',
        key: 'featured',
        label: 'Featured',
        searchable: true
      )
      expect(definition).not_to be_valid
      expect(definition.errors[:searchable]).to be_present
    end

    it 'allows sortable on short_text and number' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               sortable: true
             )).to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Number',
               key: 'priority',
               label: 'Priority',
               sortable: true
             )).to be_valid
    end

    it 'rejects sortable on long_text' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::LongText',
        key: 'description',
        label: 'Description',
        sortable: true
      )
      expect(definition).not_to be_valid
      expect(definition.errors[:sortable].first).to include('short text', 'number')
      expect(definition.errors[:sortable].first).not_to include('long text')
    end

    it 'rejects changing field_type to a non-searchable class while searchable stays true' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        searchable: true
      )
      definition.field_type = 'boolean'
      expect(definition).not_to be_valid
      expect(definition.errors[:searchable]).to be_present
    end

    it 'rejects changing field_type to a non-sortable class while sortable stays true' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        sortable: true
      )
      definition.field_type = 'long_text'
      expect(definition).not_to be_valid
      expect(definition.errors[:sortable]).to be_present
    end
  end

  describe 'field_type= with an extension-registered class' do
    # Extensions register their own custom-field classes, which have no token
    # in the built-in vocabulary — they are addressed by class name.
    #
    # The double is deliberately defined outside the Spree namespace: it stands
    # in for a third-party extension's class, which is exactly the case that
    # regressed. Namespacing it under Spree would not exercise it.
    before do
      stub_const('PluginExtension::CustomFields::Color', Class.new(Spree::CustomField))
      allow(Spree.custom_fields).to receive(:types).
        and_return(described_class.available_types + [PluginExtension::CustomFields::Color])
    end

    it 'accepts the registered class name' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        key: 'custom_field_21',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product'
      )
      definition.field_type = 'PluginExtension::CustomFields::Color'

      expect(definition).to be_valid
      expect(definition.field_type).to eq('PluginExtension::CustomFields::Color')
    end

    it 'rejects a class name that is not registered' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        key: 'custom_field_22',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product'
      )
      definition.field_type = 'Unregistered::CustomFields::Color'

      expect(definition).not_to be_valid
      expect(definition.errors[:field_type]).to be_present
    end
  end

  describe '.searchable_field_type_tokens / .sortable_field_type_tokens' do
    it 'derives tokens from custom_field type class capabilities' do
      expect(described_class.searchable_field_type_tokens).to match_array(%w[short_text long_text number date date_time choice])
      expect(described_class.sortable_field_type_tokens).to match_array(%w[short_text number date date_time choice])
    end

    it 'refuses sortable on a choice field that allows several values' do
      definition = choice_field(validations: { choices: [{ value: 'a' }, { value: 'b' }], multiple: true }, sortable: true)

      expect(definition).not_to be_valid
      expect(definition.errors[:sortable]).to be_present
      expect(choice_field(sortable: true)).to be_valid
    end
  end

  describe 'storefront_visible default' do
    it 'is hidden from the storefront unless the merchant asks' do
      expect(described_class.new.storefront_visible).to be(false)
    end
  end

  describe 'storefront_writable' do
    it 'defaults to false' do
      expect(described_class.new.storefront_writable).to be(false)
    end

    it 'is allowed on order, customer and line item fields that shoppers can see' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               field_type: 'Spree::CustomFields::ShortText',
               storefront_visible: true,
               resource_type: 'Spree::Order',
               key: 'order_notes',
               label: 'Order Notes',
               storefront_writable: true
             )).to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               field_type: 'Spree::CustomFields::ShortText',
               storefront_visible: true,
               resource_type: Spree.customer_class.name,
               key: 'user_preference',
               label: 'User Preference',
               storefront_writable: true
             )).to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               field_type: 'Spree::CustomFields::ShortText',
               storefront_visible: true,
               resource_type: 'Spree::LineItem',
               key: 'engraving',
               label: 'Engraving',
               storefront_writable: true
             )).to be_valid
      expect(described_class.enabled_resource_types).to include(a_hash_including(resource_type: 'line_item', storefront_writable: true))
    end

    it 'is refused on other resources' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        key: 'custom_field_26',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        storefront_writable: true
      )

      expect(definition).not_to be_valid
      expect(definition.errors.details[:storefront_writable]).to include(error: :resource_not_storefront_writable)
    end

    it 'is refused on JSON and rich text fields' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        field_type: 'Spree::CustomFields::Json',
        key: 'metadata',
        label: 'Metadata',
        storefront_writable: true
      )

      expect(definition).not_to be_valid
      expect(definition.errors.details[:storefront_writable]).to include(error: :field_type_not_storefront_writable)
    end

    it 'is refused on an admin-only field' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Order',
        key: 'order_notes',
        label: 'Order Notes',
        storefront_visible: false,
        storefront_writable: true
      )

      expect(definition).not_to be_valid
      expect(definition.errors.details[:storefront_writable]).to include(error: :requires_storefront_visible)
    end
  end

  describe 'fixed types' do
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

    it 'rejects a field_type change on a saved definition' do
      definition.field_type = 'short_text'

      expect(definition).not_to be_valid
      expect(definition.errors[:field_type]).to include(I18n.t('spree.errors.messages.custom_field_type_cannot_change'))
    end

    it 'rejects a resource_type change on a saved definition' do
      definition.resource_type = 'order'

      expect(definition).not_to be_valid
      expect(definition.errors[:resource_type]).to be_present
    end

    it 'accepts the same types named by their API tokens' do
      definition.field_type = 'number'
      definition.resource_type = 'product'

      expect(definition).to be_valid
    end
  end

  describe 'validations' do
    it 'stores bounds in the canonical form of the type' do
      number = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Number',
        key: 'priority',
        label: 'Priority',
        validations: { 'min' => '1', 'max' => '2.5' }
      )
      date_time = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::DateTime',
        key: 'pickup_at',
        label: 'Pickup at',
        validations: { min: '2026-01-01T10:00:00+02:00' }
      )

      expect(number.validation_rules).to eq('min' => 1, 'max' => '2.5')
      expect(date_time.validation_rules).to eq('min' => '2026-01-01T08:00:00Z')
    end

    it 'treats empty rules as none' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_32',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        validations: {}
      )

      expect(definition.validations).to be_nil
      expect(definition.validation_rules).to eq({})
      expect(definition).not_to be_required
    end

    it 'rejects rules that do not apply to the field type' do
      definition = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::Boolean',
        key: 'featured',
        label: 'Featured',
        validations: { min: 1 }
      )

      expect(definition).not_to be_valid
      expect(definition.errors[:validations].first).to include('min')
    end

    it 'rejects a bound the type cannot read, and min above max' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Date',
               key: 'delivery_date',
               label: 'Delivery date',
               validations: { min: 'soon' }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { min: -1 }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        key: 'title',
        label: 'Title',
        validations: { max: '010' }
      ).tap(&:valid?).validation_rules['max']).to eq(10)
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { min: 5, max: 2 }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { min: 2, max: 5, required: true }
             )).to be_valid
    end

    it 'takes a regex on text fields only when it compiles and runs in linear time' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { regex: '[A-Z]{3}-\\d{4}' }
             )).to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::LongText',
               key: 'description',
               label: 'Description',
               validations: { regex: '(?i)abc' }
             )).to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { regex: '(a' }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { regex: 'a)|(b' }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { regex: '(a)\\1' }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { regex: 'a' * 256 }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::ShortText',
               key: 'title',
               label: 'Title',
               validations: { regex: 1 }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Number',
               key: 'priority',
               label: 'Priority',
               validations: { regex: '\\d+' }
             )).not_to be_valid
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               field_type: 'Spree::CustomFields::Number',
               key: 'priority',
               label: 'Priority',
               validations: { regex: '' }
             )).to be_valid
    end

    it 'rejects a non-boolean required or multiple' do
      expect(Spree::CustomFieldDefinition.new(
               namespace: 'custom',
               key: 'custom_field_48',
               label: 'Custom Field',
               field_type: 'Spree::CustomFields::ShortText',
               resource_type: 'Spree::Product',
               storefront_visible: true,
               validations: { required: 'yes' }
             )).not_to be_valid
    end

    it 'requires choices on a choice field, unique by value, labelled by value when unlabelled' do
      expect(choice_field(validations: nil)).not_to be_valid
      expect(choice_field(validations: { choices: [{ value: 'a' }, { value: 'a' }] })).not_to be_valid
      expect(choice_field(validations: { choices: ['a'] })).not_to be_valid

      definition = choice_field(validations: { choices: [{ value: ' a ' }] }).tap(&:save!)
      expect(definition.validation_rules['choices']).to eq([{ 'value' => 'a', 'label' => 'a' }])
    end
  end

  describe '#filter_key' do
    it 'combines the namespace and key' do
      custom_field_definition = Spree::CustomFieldDefinition.new(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'custom',
        key: 'material'
      )

      expect(custom_field_definition.filter_key).to eq('cf_custom_material')
    end

    it 'persists the value so it can be queried' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'custom',
        key: 'material'
      )

      expect(custom_field_definition.reload[:filter_key]).to eq('cf_custom_material')
    end

    it 'follows a renamed namespace or key' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'custom',
        key: 'material'
      )

      custom_field_definition.update!(namespace: 'specs', key: 'fabric')

      expect(custom_field_definition.reload[:filter_key]).to eq('cf_specs_fabric')
    end

    # The upgrade migration suffixes one of a colliding pair. Recomputing on an
    # unrelated edit would undo that and leave the row permanently unsaveable.
    it 'keeps a suffixed value when neither segment changes' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'a',
        key: 'b_c'
      )
      described_class.where(id: custom_field_definition.id).update_all(filter_key: 'cf_a_b_c_2')

      custom_field_definition.reload.update!(label: 'Renamed')

      expect(custom_field_definition.reload[:filter_key]).to eq('cf_a_b_c_2')
    end
  end

  describe 'store scoping' do
    let(:other_store) { spree_stores(:other) }

    it 'defaults to the current store' do
      Spree::Current.store = @default_store

      expect(Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_53',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        store: nil
      ).store).to eq(@default_store)
    ensure
      Spree::Current.store = nil
    end

    it 'allows the same namespace and key in two stores' do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: @default_store,
        resource_type: 'Spree::Product',
        namespace: 'custom',
        key: 'material'
      )
      twin = Spree::CustomFieldDefinition.new(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: other_store,
        resource_type: 'Spree::Product',
        namespace: 'custom',
        key: 'material'
      )

      expect(twin).to be_valid
    end

    it 'refuses to move a saved definition to another store' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_56',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        store: @default_store
      )

      custom_field_definition.store = other_store

      expect(custom_field_definition).not_to be_valid
      expect(custom_field_definition.errors[:store]).to be_present
    end
  end

  describe 'filter_key uniqueness' do
    # (a_b, c) and (a, b_c) both flatten to `cf_a_b_c`, which would make one
    # definition unreachable via sort/filter params.
    it 'rejects a definition whose filter_key collides across a different namespace split' do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product',
        namespace: 'a_b',
        key: 'c'
      )
      colliding = Spree::CustomFieldDefinition.new(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product',
        namespace: 'a',
        key: 'b_c'
      )

      expect(colliding).not_to be_valid
      expect(colliding.errors[:filter_key]).to be_present
    end

    it 'allows the same namespace/key split on a different resource type' do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product',
        namespace: 'a_b',
        key: 'c'
      )
      other_resource = Spree::CustomFieldDefinition.new(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Variant',
        namespace: 'a',
        key: 'b_c'
      )

      expect(other_resource).to be_valid
    end

    it 'does not flag a persisted definition against itself' do
      custom_field_definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'custom',
        key: 'material'
      )

      custom_field_definition.label = 'Renamed'

      expect(custom_field_definition).to be_valid
    end
  end

  describe 'Ransack allowlist' do
    it 'allows filtering by searchable and sortable' do
      matching = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        label: 'Title',
        searchable: true,
        sortable: true,
        key: 'ransack_match'
      )
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        field_type: 'Spree::CustomFields::ShortText',
        label: 'Title',
        key: 'ransack_other'
      )

      result = described_class.ransack(searchable_eq: true, sortable_eq: true).result
      expect(result).to include(matching)
      expect(result.map(&:key)).not_to include('ransack_other')
    end
  end

  describe 'choices' do
    let(:definition) { choice_field.tap(&:save!) }

    it 'stores each choice as a row, in the order given' do
      expect(definition.choices.map { |choice| [choice.value, choice.label, choice.position] }).
        to eq([['a', 'Zone A', 0], ['b', 'Zone B', 1], ['c', 'Zone C', 2]])
      expect(definition.validations).to be_nil
    end

    it 'keeps the row of a choice the new list still names, and removes the others' do
      kept = definition.choices.find_by(value: 'b')

      definition.update!(validations: { choices: [{ value: 'd', label: 'Zone D' }, { value: 'b', label: 'Zone B+' }] })

      expect(definition.choices.reload.map { |choice| [choice.id == kept.id, choice.value, choice.label] }).
        to eq([[false, 'd', 'Zone D'], [true, 'b', 'Zone B+']])
    end

    it 'leaves the choices alone when the rules are not written' do
      expect { definition.update!(label: 'Warehouse zone') }.not_to(change { definition.choices.reload.map(&:id) })
    end

    it 'refuses rules that leave a choice field without choices' do
      expect(definition.update(validations: { required: true })).to be(false)
      expect(definition.reload.choices.size).to eq(3)
    end

    it 'refuses choices on a field of another type' do
      text = Spree::CustomFieldDefinition.new(
        namespace: 'custom',
        key: 'custom_field_64',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        validations: { choices: [{ value: 'a' }] }
      )

      expect(text).not_to be_valid
      expect(text.errors.details[:validations]).to include(a_hash_including(error: :validation_unknown_rule, rules: 'choices'))
    end

    it 'refuses a choice value too long to store' do
      expect(choice_field(validations: { choices: [{ value: 'a' * 256 }] })).not_to be_valid
    end

    # Two saves at once can each add the same choice.
    it 'removes a second row of a choice the list names once' do
      definition.choices.create!(value: 'a', label: 'Duplicate', position: 9)

      definition.update!(validations: definition.validation_rules)

      expect(definition.choices.reload.map { |choice| [choice.value, choice.label] }).
        to eq([['a', 'Zone A'], ['b', 'Zone B'], ['c', 'Zone C']])
    end

    it 'keeps a list whose save was rolled back for the next attempt' do
      definition.transaction do
        definition.update!(validations: { choices: [{ value: 'z', label: 'Zone Z' }] })
        raise ActiveRecord::Rollback
      end
      expect(Spree::CustomFieldChoice.where(custom_field_definition_id: definition.id).pluck(:value)).to eq(%w[a b c])

      definition.save!

      expect(definition.choices.reload.map(&:value)).to eq(%w[z])
    end

    it 'forgets a list that was assigned and never saved once it is reloaded' do
      definition.validations = { choices: [{ value: 'z', label: 'Zone Z' }] }
      definition.reload
      definition.update!(label: 'Warehouse zone')

      expect(definition.choice_values).to eq(%w[a b c])
    end

    it 'marks the definition as changed when only a choice changes' do
      definition.update_column(:updated_at, 1.day.ago)

      definition.update!(validations: definition.validation_rules.merge('choices' => [{ 'value' => 'a', 'label' => 'North' }]))

      expect(definition.reload.updated_at).to be > 1.minute.ago
    end

    it 'removes the choices with the definition' do
      definition.destroy!

      expect(Spree::CustomFieldChoice.where(custom_field_definition_id: definition.id)).to be_empty
    end
  end

  describe 'translations' do
    let(:store) { @default_store }
    let(:definition) { choice_field(store: store).tap(&:save!) }
    let(:choice) { definition.choices.find_by(value: 'a') }

    before do
      store.default_market.update!(supported_locales: 'en,de,fr')
      store.reload
      allow(Spree::Current).to receive(:store).and_return(store)
      definition.upsert_translations('de' => { 'label' => 'Lagerzone' })
      choice.upsert_translations('de' => { 'label' => 'Zone Nord' })
    end

    it 'reads the label in the language asked for, falling back to the default' do
      expect(definition.reload.label).to eq('Zone')
      expect(Mobility.with_locale(:de) { definition.label }).to eq('Lagerzone')
      expect(Mobility.with_locale(:fr) { definition.label }).to eq('Zone')
    end

    it 'reads each choice label in the language asked for, falling back to the default' do
      labels = ->(locale) { Mobility.with_locale(locale) { definition.reload.choices.map(&:label) } }

      expect(labels.call(:de)).to eq(['Zone Nord', 'Zone B', 'Zone C'])
      expect(labels.call(:fr)).to eq(['Zone A', 'Zone B', 'Zone C'])
    end

    it 'shows a chosen value by its translated label' do
      custom_field = spree_products(:shirt).set_custom_field(definition, 'a')

      expect(Mobility.with_locale(:de) { custom_field.reload.display_value }).to eq('Zone Nord')
      expect(custom_field.reload.display_value).to eq('Zone A')
    end

    it 'stores a plain label write as the default-language label, whatever the locale' do
      Mobility.with_locale(:de) { definition.update!(label: 'Warehouse zone') }

      expect(definition.reload[:label]).to eq('Warehouse zone')
      expect(Mobility.with_locale(:de) { definition.label }).to eq('Lagerzone')
    end

    it 'keeps the translations of a choice that is relabelled, and drops those of one that is removed' do
      definition.update!(validations: { choices: [{ value: 'a', label: 'North' }] })

      expect(Mobility.with_locale(:de) { definition.choices.reload.map(&:label) }).to eq(['Zone Nord'])
      expect(Spree::CustomFieldChoice::Translation.count).to eq(1)
    end

    it 'searches and filters by the default-language label, whatever the locale' do
      Mobility.with_locale(:de) do
        expect(described_class.ransack(label_cont: 'Zon').result).to include(definition)
        expect(described_class.where(label: 'Zone')).to include(definition)
      end
    end

    it 'refuses a translated label too long to store' do
      [definition, choice].each do |record|
        expect { record.upsert_translations('de' => { 'label' => 'x' * 256 }) }.to raise_error(ActiveRecord::RecordInvalid)
      end
    end

    it 'translates choices alongside their definition' do
      expect(Spree::Translations.children_of(definition)).to eq(definition.choices.to_a)
      expect(described_class.translation_write_permission).to eq('write_settings')
      expect(Spree::CustomFieldChoice.translation_write_permission).to eq('write_settings')
    end

    it 'finds choices through the store of their definition' do
      foreign = choice_field(store: spree_stores(:other), key: 'foreign_zone').tap(&:save!)

      expect(Spree::CustomFieldChoice.for_store(store)).to include(choice)
      expect(Spree::CustomFieldChoice.for_store(store)).not_to include(*foreign.choices)
    end
  end

  describe '#csv_header_name' do
    it 'returns the CSV header name with custom_field prefix' do
      custom_field_definition = Spree::CustomFieldDefinition.new(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'custom',
        key: 'field1'
      )
      expect(custom_field_definition.csv_header_name).to eq('custom_field.custom.field1')
    end
  end

  describe '#full_key' do
    it 'returns the full key with namespace' do
      custom_field_definition = Spree::CustomFieldDefinition.new(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        resource_type: 'Spree::Product',
        storefront_visible: true,
        namespace: 'custom',
        key: 'field1'
      )
      expect(custom_field_definition.full_key).to eq('custom.field1')
    end
  end
end
