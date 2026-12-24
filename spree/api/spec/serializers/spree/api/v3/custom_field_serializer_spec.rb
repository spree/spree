require 'spec_helper'

RSpec.describe Spree::Api::V3::CustomFieldSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }
  let(:custom_field_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      key: 'custom_field_1',
      label: 'Custom Field',
      field_type: 'Spree::CustomFields::ShortText',
      storefront_visible: true,
      resource_type: 'Spree::Product'
    )
  end
  let(:custom_field) do
    Spree::CustomField.create!(
      type: 'Spree::CustomFields::ShortText',
      resource: product,
      custom_field_definition: custom_field_definition,
      value: 'test value'
    )
  end
  let(:base_params) { { store: store, currency: 'USD' } }

  # A split checkout of two sellers, an order each.
  def create_order_group
    group = Spree::OrderGroup.create!(store: store, customer: spree_customers(:sam), currency: 'USD', email: 'sam@example.com')
    spree_orders(:other_empty, :third_empty).zip(spree_sellers(:northwind, :lakeside)) do |order, seller|
      order.update!(order_group: group, seller: seller, customer: group.customer)
    end
    group.tap { group.orders.reload }
  end

  describe 'store serializer' do
    subject { described_class.new(custom_field, params: base_params).to_h }

    it 'includes key as full_key' do
      expect(subject['key']).to eq(custom_field.full_key)
      expect(subject['key']).to include('.')
    end

    it 'includes label' do
      expect(subject['label']).to eq(custom_field.label)
    end

    it 'names the field type by its token, never the Ruby class' do
      expect(subject['field_type']).to eq('short_text')
      expect(subject).not_to have_key('type')
    end

    it 'includes serialized value' do
      expect(subject['value']).to eq('test value')
    end

    it 'does not include display_on' do
      expect(subject).not_to have_key('display_on')
    end
  end
end

RSpec.describe Spree::Api::V3::Admin::CustomFieldSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }
  let(:custom_field_definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      key: 'custom_field_2',
      label: 'Custom Field',
      field_type: 'Spree::CustomFields::ShortText',
      resource_type: 'Spree::Product',
      storefront_visible: false
    )
  end
  let(:custom_field) do
    Spree::CustomField.create!(
      type: 'Spree::CustomFields::ShortText',
      resource: product,
      custom_field_definition: custom_field_definition,
      value: 'admin value'
    )
  end
  let(:base_params) { { store: store, currency: 'USD' } }

  # A split checkout of two sellers, an order each.
  def create_order_group
    group = Spree::OrderGroup.create!(store: store, customer: spree_customers(:sam), currency: 'USD', email: 'sam@example.com')
    spree_orders(:other_empty, :third_empty).zip(spree_sellers(:northwind, :lakeside)) do |order, seller|
      order.update!(order_group: group, seller: seller, customer: group.customer)
    end
    group.tap { group.orders.reload }
  end

  describe 'admin serializer' do
    subject { described_class.new(custom_field, params: base_params).to_h }

    it 'includes standard attributes' do
      expect(subject).to include(
        'key' => custom_field.full_key,
        'label' => custom_field.label,
        'field_type' => custom_field.field_type,
        'value' => 'admin value'
      )
    end

    it 'includes storefront_visible as false for admin-only definitions' do
      expect(subject['storefront_visible']).to be false
    end

    it 'includes storefront_visible as true for storefront-visible definitions' do
      public_definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_3',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product'
      )
      public_custom_field = Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: product,
        custom_field_definition: public_definition,
        value: 'public value'
      )
      result = described_class.new(public_custom_field, params: base_params).to_h
      expect(result['storefront_visible']).to be true
    end

    it 'does not include display_on' do
      expect(subject).not_to have_key('display_on')
    end
  end

  # Every Store API record that can carry custom fields offers them on
  # `expand=custom_fields`: storefront visible values on the Store API, every
  # value on the Admin API.
  describe 'custom_fields expand' do
    let(:address) { spree_addresses(:home) }
    let(:public_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_4',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Address'
      )
    end
    let(:private_definition) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_5',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: false,
        resource_type: 'Spree::Address'
      )
    end
    let(:expand_params) { base_params.merge(expand: ['custom_fields']) }

    before do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: address,
        custom_field_definition: public_definition,
        value: 'public'
      )
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: address,
        custom_field_definition: private_definition,
        value: 'private'
      )
    end

    it 'is omitted unless asked for' do
      expect(Spree::Api::V3::AddressSerializer.new(address, params: base_params).to_h).not_to have_key('custom_fields')
    end

    it 'sends only storefront visible values on the Store API' do
      result = Spree::Api::V3::AddressSerializer.new(address, params: expand_params).to_h

      expect(result['custom_fields'].pluck('value')).to eq(['public'])
    end

    it 'sends every value on the Admin API' do
      result = Spree::Api::V3::Admin::AddressSerializer.new(address, params: expand_params).to_h

      expect(result['custom_fields'].pluck('value')).to contain_exactly('public', 'private')
    end

    it 'is offered by every Store API serializer of a record that can carry custom fields' do
      serializers = %w[
        Address Category Claim Collection Company CreditCard Customer DeliveryMethod Fulfillment GiftCard
        LineItem Media NewsletterSubscriber OptionType OptionValue Order Payment PaymentMethod PaymentSource
        Product Return Seller StoreCredit Variant
      ]

      serializers.each do |name|
        expect(Spree::Api::V3.const_get("#{name}Serializer")._attributes).to have_key(:custom_fields), name
        expect(Spree::Api::V3::Admin.const_get("#{name}Serializer")._attributes).to have_key(:custom_fields), name
      end
    end

    # Webhooks carry the Store payload, so an admin-only value never leaves the back office.
    it 'is sent in every order, order group and customer event payload, storefront visible values only' do
      order = spree_orders(:empty)
      customer = spree_customers(:jane)
      group = create_order_group
      { order => 'Spree::Order', group.orders.first => 'Spree::Order', customer => Spree.customer_class.name }.each do |record, resource_type|
        visible = Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: "custom_field_#{SecureRandom.hex(3)}",
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          store: store,
          resource_type: resource_type
        )
        admin_only = Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          key: "custom_field_#{SecureRandom.hex(3)}",
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: false,
          store: store,
          resource_type: resource_type
        )
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: record,
          custom_field_definition: visible,
          value: 'public'
        )
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: record,
          custom_field_definition: admin_only,
          value: 'private'
        )
      end

      expect(order.reload.event_payload_for('order.updated')['custom_fields'].pluck('value')).to eq(['public'])
      expect(customer.reload.event_payload_for('user.updated')['custom_fields'].pluck('value')).to eq(['public'])
      group_orders = group.reload.event_payload_for('order_group.completed')['orders']
      expect(group_orders.flat_map { |child| child['custom_fields'] }.pluck('value')).to eq(['public'])
    end

    # A payload is built in the language of the request that caused the event.
    it 'reads labels and text in that language in an event payload, falling back to the default language' do
      store.default_market.update!(supported_locales: 'en,de')
      order = spree_orders(:empty)
      zone = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'zone',
        label: 'Zone',
        field_type: 'Spree::CustomFields::Choice',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        store: store,
        validations: { choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }] }
      )
      note = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        store: store,
        key: 'note',
        label: 'Note'
      )
      zone.upsert_translations('de' => { 'label' => 'Lagerzone' })
      zone.choices.first.upsert_translations('de' => { 'label' => 'Zone Nord' })
      order.set_custom_field(zone, 'a')
      order.set_custom_field(note, 'Ring twice').upsert_translations('de' => { 'value' => 'Zweimal klingeln' })
      fields = ->(payload) { payload['custom_fields'].map { |field| field.values_at('label', 'value', 'display_value') } }

      expect(fields.call(Mobility.with_locale(:de) { order.reload.event_payload_for('order.updated') })).
        to eq([['Lagerzone', 'a', 'Zone Nord'], ['Note', 'Zweimal klingeln', 'Zweimal klingeln']])
      expect(fields.call(order.reload.event_payload_for('order.updated'))).
        to eq([['Zone', 'a', 'Zone A'], ['Note', 'Ring twice', 'Ring twice']])
    end

    it 'is sent on each line of an order and order group event payload, storefront visible values only' do
      group = create_order_group
      order = group.orders.first
      line_item = Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, price: 10, order: order)
      visible = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store
      )
      admin_only = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: false,
        store: store,
        resource_type: 'Spree::LineItem',
        key: 'packing_note'
      )
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: line_item,
        custom_field_definition: visible,
        value: 'Anna'
      )
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: line_item,
        custom_field_definition: admin_only,
        value: 'fragile'
      )

      items = order.reload.event_payload_for('order.updated')['items']
      expect(items.flat_map { |item| item['custom_fields'] }.pluck('value')).to eq(['Anna'])
      group_items = group.reload.event_payload_for('order_group.completed')['orders'].flat_map { |child| child['items'] }
      expect(group_items.flat_map { |item| item['custom_fields'] }.pluck('value')).to eq(['Anna'])
    end
  end
end
