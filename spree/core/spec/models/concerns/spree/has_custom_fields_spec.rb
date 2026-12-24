require 'spec_helper'

RSpec.describe Spree::HasCustomFields, type: :concern do
  use_record_fixtures

  let(:product) { spree_products(:shirt) }

  describe '.with_custom_field_key' do
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'foo',
        resource_type: 'Spree::Product'
      )
    end
    let!(:custom_field) do
      Spree::CustomField.create!(
        value: 'test_value',
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: definition
      )
    end

    it 'returns products with the given custom_field key' do
      expect(Spree::Product.with_custom_field_key('custom.foo')).to include(product)
    end

    it 'does not return products without the given custom_field key' do
      other_product = spree_products(:cap)
      expect(Spree::Product.with_custom_field_key('custom.foo')).not_to include(other_product)
    end
  end

  describe '.with_custom_field_key_value' do
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'bar',
        resource_type: 'Spree::Product'
      )
    end
    let!(:custom_field) do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: definition,
        value: 'baz'
      )
    end

    it 'returns products with the given custom_field key and value' do
      expect(Spree::Product.with_custom_field_key_value('custom.bar', 'baz')).to include(product)
    end

    it 'does not return products with the key but different value' do
      expect(Spree::Product.with_custom_field_key_value('custom.bar', 'other')).not_to include(product)
    end
  end

  describe '#set_custom_field and #get_custom_field' do
    it 'creates and retrieves a custom_field by key_with_namespace' do
      expect {
        product.set_custom_field('custom.foo', 'bar')
      }.to change { product.custom_fields.count }.by(1)

      custom_field = product.get_custom_field('custom.foo')
      expect(custom_field).to be_present
      expect(custom_field.value).to eq('bar')
      expect(custom_field.custom_field_definition.namespace).to eq('custom')
      expect(custom_field.custom_field_definition.key).to eq('foo')
    end

    it 'updates the value if the custom_field already exists' do
      product.set_custom_field('custom.foo', 'bar')
      expect {
        product.set_custom_field('custom.foo', 'baz')
      }.not_to change { product.custom_fields.count }
      expect(product.get_custom_field('custom.foo').value).to eq('baz')
    end

    it 'refreshes an already loaded list of storefront values, so an event published next carries the change' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'shown',
        resource_type: 'Spree::Product'
      )
      product.set_custom_field(definition, 'before')
      expect(product.storefront_custom_fields.map(&:value)).to eq(['before'])

      product.set_custom_field(definition, 'after')
      expect(product.storefront_custom_fields.map(&:value)).to eq(['after'])

      product.set_custom_field(definition, '')
      expect(product.storefront_custom_fields).to be_empty
    end

    it 'accepts a CustomFieldDefinition instance' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'bar',
        resource_type: 'Spree::Product'
      )

      product.set_custom_field(definition, 'value-from-instance')

      expect(product.get_custom_field('custom.bar').value).to eq('value-from-instance')
    end

    it 'accepts a prefixed-id String' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'pref',
        resource_type: 'Spree::Product'
      )

      product.set_custom_field(definition.prefixed_id, 'value-from-prefixed')

      expect(product.get_custom_field('custom.pref').value).to eq('value-from-prefixed')
    end

    it 'accepts a raw integer id' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'intid',
        resource_type: 'Spree::Product'
      )

      product.set_custom_field(definition.id, 'value-from-int')

      expect(product.get_custom_field('custom.intid').value).to eq('value-from-int')
    end

    it 'destroys an existing custom_field when the value is nil' do
      product.set_custom_field('custom.foo', 'bar')
      expect {
        product.set_custom_field('custom.foo', nil)
      }.to change { product.custom_fields.count }.by(-1)
    end

    it 'destroys an existing custom_field when the value is an empty/whitespace string' do
      product.set_custom_field('custom.foo', 'bar')
      expect {
        product.set_custom_field('custom.foo', '   ')
      }.to change { product.custom_fields.count }.by(-1)
    end

    it 'preserves Boolean false (not blank)' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        storefront_visible: true,
        namespace: 'custom',
        key: 'flag',
        resource_type: 'Spree::Product',
        field_type: 'Spree::CustomFields::Boolean'
      )

      product.set_custom_field(definition, false)

      mf = product.get_custom_field('custom.flag')
      expect(mf).to be_present
      # Boolean custom_field serializes to a stringified value depending on adapter.
      expect(mf.value).to be_in(['false', 'f', false])
    end

    it 'preserves Numeric 0 (not blank)' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        storefront_visible: true,
        namespace: 'custom',
        key: 'count',
        resource_type: 'Spree::Product',
        field_type: 'Spree::CustomFields::Number'
      )

      product.set_custom_field(definition, 0)

      mf = product.get_custom_field('custom.count')
      expect(mf).to be_present
      expect(mf.value.to_s).to eq('0')
    end

    it 'preserves an empty Array value (JSON custom_field)' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        storefront_visible: true,
        namespace: 'custom',
        key: 'tags_json',
        resource_type: 'Spree::Product',
        field_type: 'Spree::CustomFields::Json'
      )

      product.set_custom_field(definition, '[]')

      mf = product.get_custom_field('custom.tags_json')
      expect(mf).to be_present
      expect(mf.value).to eq('[]')
    end

    it 'preserves an empty Hash value (JSON custom_field)' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        storefront_visible: true,
        namespace: 'custom',
        key: 'meta_json',
        resource_type: 'Spree::Product',
        field_type: 'Spree::CustomFields::Json'
      )

      product.set_custom_field(definition, '{}')

      mf = product.get_custom_field('custom.meta_json')
      expect(mf).to be_present
      expect(mf.value).to eq('{}')
    end

    it 'raises ArgumentError on a prefixed-id-shaped string that decodes to no real definition' do
      # Sqids decodes any alphanumeric string to *some* integer; the
      # existence check ensures we don't silently address a phantom id.
      expect {
        product.set_custom_field('cfdef_garbage', 'x')
      }.to raise_error(ArgumentError, /Unknown custom field definition id/)
    end

    it 'raises ArgumentError on a bare non-numeric string' do
      expect {
        product.set_custom_field('nope', 'x')
      }.to raise_error(ArgumentError, /Invalid custom field definition reference/)
    end

    it 'raises ArgumentError on a non-supported type' do
      expect {
        product.set_custom_field(Object.new, 'x')
      }.to raise_error(ArgumentError, /Invalid definition_or_key/)
    end

    # Definitions are store-owned, so a record must not end up carrying one
    # from another store — whichever of the accepted shapes names it.
    context 'with a definition owned by another store' do
      let(:foreign) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          store: spree_stores(:other),
          namespace: 'custom',
          key: 'supplier',
          resource_type: 'Spree::Product'
        )
      end

      it 'refuses the record itself' do
        expect { product.set_custom_field(foreign, 'x') }.to raise_error(ArgumentError, /Unknown custom field definition/)
      end

      it 'refuses its prefixed id' do
        expect { product.set_custom_field(foreign.prefixed_id, 'x') }.to raise_error(ArgumentError, /Unknown custom field definition/)
      end

      it 'refuses its raw id' do
        expect { product.set_custom_field(foreign.id, 'x') }.to raise_error(ArgumentError, /Unknown custom field definition/)
      end

      it 'writes nothing' do
        expect {
          begin
            product.set_custom_field(foreign, 'x')
          rescue ArgumentError
            nil
          end
        }.not_to change { Spree::CustomField.count }
      end
    end
  end

  describe '#has_custom_field?' do
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'foo',
        resource_type: 'Spree::Product'
      )
    end

    it 'returns true if custom_field exists for string key_with_namespace' do
      product.set_custom_field('custom.foo', 'bar')
      expect(product.has_custom_field?('custom.foo')).to be true
    end

    it 'returns false if custom_field does not exist for string key_with_namespace' do
      expect(product.has_custom_field?('custom.foo')).to be false
    end

    it 'returns true if custom_field exists for CustomFieldDefinition' do
      product.set_custom_field('custom.foo', 'bar')
      expect(product.has_custom_field?(definition)).to be true
    end

    it 'returns false if custom_field does not exist for CustomFieldDefinition' do
      expect(product.has_custom_field?(definition)).to be false
    end

    it 'raises ArgumentError for invalid key_with_namespace' do
      expect {
        product.has_custom_field?(123)
      }.to raise_error(ArgumentError)
    end
  end

  describe 'accepts_nested_attributes_for :custom_fields' do
    let!(:definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'foo',
        resource_type: 'Spree::Product'
      )
    end

    it 'creates custom_field via nested attributes' do
      attrs = {
        custom_fields_attributes: [
          {
            custom_field_definition_id: definition.id,
            value: 'nested value',
            type: definition.field_type_class_name
          }
        ]
      }
      expect {
        product.update(attrs)
      }.to change { product.custom_fields.count }.by(1)
      expect(product.custom_fields.last.value).to eq('nested value')
    end

    it 'rejects custom_field if custom_field_definition_id is blank' do
      attrs = {
        custom_fields_attributes: [
          {
            custom_field_definition_id: nil,
            value: 'should not be saved',
            type: definition.field_type_class_name
          }
        ]
      }
      expect {
        product.update(attrs)
      }.not_to change { product.custom_fields.count }
    end

    it 'rejects custom_field if id and value are blank' do
      attrs = {
        custom_fields_attributes: [
          {
            custom_field_definition_id: definition.id,
            value: '',
            id: nil,
            type: definition.field_type_class_name
          }
        ]
      }
      expect {
        product.update(attrs)
      }.not_to change { product.custom_fields.count }
    end

    context 'auto-destroy custom_fields with empty values' do
      let!(:custom_field) do
        Spree::CustomField.create!(
          resource: product,
          custom_field_definition: definition,
          value: 'initial value',
          type: definition.field_type_class_name
        )
      end

      it 'destroys existing custom_field when value is set to nil' do
        attrs = {
          custom_fields_attributes: [
            {
              id: custom_field.id,
              custom_field_definition_id: definition.id,
              value: nil,
              type: definition.field_type_class_name
            }
          ]
        }
        expect {
          product.update(attrs)
        }.to change { product.custom_fields.count }.by(-1)
      end

      it 'handles multiple custom_fields correctly' do
        other_definition = Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          namespace: 'custom',
          key: 'bar',
          resource_type: 'Spree::Product'
        )
        other_custom_field = Spree::CustomField.create!(
          resource: product,
          custom_field_definition: other_definition,
          value: 'other value',
          type: other_definition.field_type_class_name
        )

        attrs = {
          custom_fields_attributes: [
            {
              id: custom_field.id,
              custom_field_definition_id: definition.id,
              value: '',
              type: definition.field_type_class_name
            },
            {
              id: other_custom_field.id,
              custom_field_definition_id: other_definition.id,
              value: 'updated other value',
              type: other_definition.field_type_class_name
            }
          ]
        }
        expect {
          product.update(attrs)
        }.to change { product.custom_fields.count }.by(-1)
        expect(product.custom_fields.pluck(:id)).not_to include(custom_field.id)
        expect(other_custom_field.reload.value).to eq('updated other value')
      end
    end
  end

  describe '#metafields_attributes=' do
    let(:definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'legacy',
        resource_type: 'Spree::Product'
      )
    end

    before { allow(Spree::Deprecation).to receive(:warn) }

    # Legacy payloads name the foreign key `metafield_definition_id`, which the
    # current writer would otherwise reject and silently drop.
    it 'accepts the legacy definition key' do
      expect {
        product.metafields_attributes = [{ metafield_definition_id: definition.id, value: 'legacy value' }]
        product.save!
      }.to change { product.custom_fields.count }.by(1)

      expect(product.get_custom_field('custom.legacy').value).to eq('legacy value')
      expect(Spree::Deprecation).to have_received(:warn).with(/metafields_attributes= is deprecated/)
    end

    it 'still accepts the current definition key' do
      expect {
        product.metafields_attributes = [{ custom_field_definition_id: definition.id, value: 'current value' }]
        product.save!
      }.to change { product.custom_fields.count }.by(1)
    end
  end

  describe '#storefront_custom_field_values=' do
    let(:store) { Spree::Store.default || spree_stores(:other) }
    let!(:gender) do
      Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: Spree.customer_class.name,
        label: 'User Preference',
        store: store,
        namespace: 'profile',
        key: 'gender',
        storefront_writable: true
      )
    end
    let!(:birthday) do
      Spree::CustomFieldDefinition.create!(
        storefront_visible: true,
        resource_type: Spree.customer_class.name,
        field_type: 'Spree::CustomFields::Date',
        label: 'Delivery date',
        store: store,
        namespace: 'profile',
        key: 'birthday',
        storefront_writable: true
      )
    end
    let(:customer) { spree_customers(:jane) }

    it 'writes the named fields and leaves the others' do
      customer.set_custom_field(birthday, '1990-01-01')

      customer.update!(storefront_custom_field_values: [{ key: 'profile.gender', value: 'female' }])

      expect(customer.reload.get_custom_field('profile.gender').value).to eq('female')
      expect(customer.get_custom_field('profile.birthday').value).to eq('1990-01-01')
    end

    it 'accepts a list keyed by position, as a form sends it' do
      customer.update!(storefront_custom_field_values: { '0' => { key: 'profile.gender', value: 'female' } })

      expect(customer.reload.get_custom_field('profile.gender').value).to eq('female')
    end

    it 'reads a lone entry as a list of one' do
      customer.update!(storefront_custom_field_values: { key: 'profile.gender', value: 'female' })

      expect(customer.reload.get_custom_field('profile.gender').value).to eq('female')
    end

    it 'removes a field written blank' do
      customer.set_custom_field(gender, 'female')

      customer.update!(storefront_custom_field_values: [{ key: 'profile.gender', value: '' }])

      expect(customer.reload.has_custom_field?('profile.gender')).to be(false)
    end

    it 'leaves the record saveable after a blank write to a field it never held' do
      customer.custom_fields.load
      customer.update!(storefront_custom_field_values: [{ key: 'profile.gender', value: '' }])

      expect(customer.filled_custom_field_definition_ids).to be_empty
      expect(customer.update(first_name: 'Zed')).to be(true)
    end

    it 'refuses a list or an object where the field takes neither' do
      [%w[a b], { a: 1 }].each do |value|
        customer.storefront_custom_field_values = [{ key: 'profile.gender', value: value }]

        expect(customer.save).to be(false)
        expect(customer.errors[:'custom_fields.profile.gender']).to include('is not a value this field accepts')
      end
      expect(customer.reload.custom_fields).to be_empty
    end

    it 'refuses a key that is unknown, not writable or for another resource, and creates no definition' do
      Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: Spree.customer_class.name,
        label: 'User Preference',
        store: store,
        namespace: 'profile',
        key: 'tier'
      )
      Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        namespace: 'profile',
        key: 'note',
        storefront_writable: true
      )

      %w[profile.unknown profile.tier profile.note].each do |key|
        customer.storefront_custom_field_values = [{ key: key, value: 'x' }]

        expect(customer.save).to be(false)
        expect(customer.errors[:'custom_fields[0].key']).to include('is not a custom field you can fill in')
      end
      expect(Spree::CustomFieldDefinition.where(key: 'unknown')).to be_empty
    end

    it 'caps the length of a value, whatever the rules say' do
      expect(customer.update(storefront_custom_field_values: [{ key: 'profile.gender', value: '&' * 5_000 }])).to be(true)

      customer.storefront_custom_field_values = [{ key: 'profile.gender', value: 'x' * 5_001 }]

      expect(customer.save).to be(false)
      expect(customer.errors.details[:'custom_fields.profile.gender']).to include(a_hash_including(error: :too_long, bound: 5_000))
    end

    it 'refuses a field named twice in one write' do
      customer.storefront_custom_field_values = [{ key: 'profile.gender', value: 'x' }, { key: 'profile.gender', value: 'y' }]

      expect(customer.save).to be(false)
      expect(customer.errors[:'custom_fields.profile.gender']).to eq(['was given more than once in this request'])
    end

    it "reports a value its rules refuse under the field's key, with its code" do
      customer.storefront_custom_field_values = [{ key: 'profile.gender', value: 'x' }, { key: 'profile.birthday', value: 'soon' }]

      expect(customer.save).to be(false)
      expect(customer.errors.attribute_names).to eq([:'custom_fields.profile.birthday'])
      expect(customer.errors.details[:'custom_fields.profile.birthday']).to include(a_hash_including(error: :invalid_date))
      expect(customer.reload.custom_fields).to be_empty
    end

    it 'reports every value its rules refuse in one write, each by its label' do
      gender.update!(label: 'Gender', validations: { max: 3 })
      birthday.update!(label: 'Date of birth')
      customer.storefront_custom_field_values = [{ key: 'profile.gender', value: 'female' }, { key: 'profile.birthday', value: 'soon' }]

      expect(customer.save).to be(false)
      expect(customer.errors.to_hash).to eq(
        'custom_fields.profile.gender': ['is too long (maximum is 3 characters)'],
        'custom_fields.profile.birthday': ['must be a date in the YYYY-MM-DD format']
      )
      expect(customer.errors.full_messages).to contain_exactly(
        'Gender is too long (maximum is 3 characters)', 'Date of birth must be a date in the YYYY-MM-DD format'
      )
      expect(customer.reload.custom_fields).to be_empty
    end

    it 'reports an unknown key, a missing required field and a refused value together' do
      gender.update!(validations: { required: true })
      customer.storefront_custom_field_values = [
        { key: 'profile.unknown', value: 'x' }, { key: 'profile.gender', value: '' }, { key: 'profile.birthday', value: 'soon' }
      ]

      expect(customer.save).to be(false)
      expect(customer.errors.attribute_names).to contain_exactly(
        :'custom_fields[0].key', :'custom_fields.profile.gender', :'custom_fields.profile.birthday'
      )
    end

    it 'checks a value without leaving it on the record' do
      customer.storefront_custom_field_values = [{ key: 'profile.birthday', value: 'soon' }]
      customer.save

      expect(customer.custom_fields).to be_empty
      expect(customer.update(storefront_custom_field_values: [{ key: 'profile.birthday', value: '1990-01-01' }])).to be(true)
      expect(customer.reload.custom_fields.map(&:value)).to eq(['1990-01-01'])
    end

    context 'with a required field' do
      before { gender.update!(validations: { required: true }) }

      it 'refuses a new record that leaves it out, saving nothing' do
        new_customer = Spree.customer_class.new(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          storefront_custom_field_values: [{ key: 'profile.birthday', value: '1990-01-01' }]
        )

        expect { expect(new_customer.save).to be(false) }.not_to change(Spree.customer_class, :count)
        expect(new_customer.errors.details[:'custom_fields.profile.gender']).to include(a_hash_including(error: :blank))
        expect(new_customer.errors.full_messages).to include("#{gender.label} can't be blank")
      end

      it 'reports a required field sent blank once, against its entry' do
        new_customer = Spree.customer_class.new(
          email: 'customer2@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          storefront_custom_field_values: [{ key: 'profile.gender', value: '' }]
        )

        expect(new_customer.save).to be(false)
        expect(new_customer.errors[:'custom_fields.profile.gender']).to eq(["can't be blank"])
      end

      it 'refuses blanking it on an existing record' do
        customer.set_custom_field(gender, 'female')

        customer.storefront_custom_field_values = [{ key: 'profile.gender', value: nil }]

        expect(customer.save).to be(false)
        expect(customer.errors[:'custom_fields.profile.gender']).to include("can't be blank")
      end

      it 'does not ask an existing record for a field the write does not name' do
        expect(customer.update(storefront_custom_field_values: [{ key: 'profile.birthday', value: '1990-01-01' }])).to be(true)
      end
    end

    context 'on a cart' do
      let(:cart) { Spree::Cart.create!(currency: 'USD', store: store) }
      let!(:delivery_date) do
        Spree::CustomFieldDefinition.create!(
          storefront_visible: true,
          resource_type: 'Spree::Order',
          field_type: 'Spree::CustomFields::Date',
          key: 'delivery_date',
          label: 'Delivery date',
          store: store,
          namespace: 'checkout',
          storefront_writable: true,
          validations: { required: true }
        )
      end

      it "writes the order's fields, and leaves a missing required one to checkout" do
        cart.update!(storefront_custom_field_values: [{ key: 'checkout.delivery_date', value: '2026-10-12' }])
        expect(cart.reload.get_custom_field('checkout.delivery_date').value).to eq('2026-10-12')

        cart.update!(storefront_custom_field_values: [{ key: 'checkout.delivery_date', value: '' }])
        expect(cart.reload.custom_fields).to be_empty
      end
    end
  end

  describe 'on a cart' do
    let(:cart) { spree_carts(:empty) }

    it 'accepts order definitions' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        key: 'order_notes',
        label: 'Order Notes',
        store: cart.store
      )

      expect(cart.set_custom_field(definition, 'Ring the bell')).to be_persisted
    end

    it 'never creates a definition from a key' do
      expect { cart.set_custom_field('checkout.gift_message', 'Hi') }.to raise_error(ArgumentError, /define "checkout.gift_message" for orders/)
      expect { Spree::Cart.ensure_custom_field_definition_exists!('checkout.gift_message') }.to raise_error(ArgumentError)
      expect(Spree::CustomFieldDefinition.where(key: 'gift_message')).to be_empty
    end
  end

  describe '#copy_custom_fields_from!' do
    let(:cart) { spree_carts(:empty) }
    let(:order) { Spree::Order.create!(email: 'buyer@example.com', store: cart.store) }
    let(:definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        field_type: 'Spree::CustomFields::Number',
        key: 'priority',
        label: 'Priority',
        store: cart.store,
        validations: { max: 5 }
      )
    end

    it 'copies the values as they are, without applying rules changed since' do
      cart.set_custom_field(definition, '4')
      definition.update!(validations: { max: 3 })

      order.copy_custom_fields_from!(cart)

      copied = order.custom_fields.sole
      expect(copied).to have_attributes(custom_field_definition_id: definition.id, value: '4', type: 'Spree::CustomFields::Number')
      expect(cart.custom_fields.count).to eq(1)
    end

    # A storefront sends the shopper's language, and checkout completes in it.
    it 'copies what the shopper wrote when the request is in another language' do
      gift_message = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: cart.store,
        key: 'gift_message'
      )
      cart.set_custom_field(gift_message, 'Joyeux anniversaire')

      Mobility.with_locale(:fr) { order.copy_custom_fields_from!(cart) }

      expect(order.custom_fields.sole[:value]).to eq('Joyeux anniversaire')
    end
  end
end
