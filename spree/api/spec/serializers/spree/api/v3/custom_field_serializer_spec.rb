require 'spec_helper'

RSpec.describe Spree::Api::V3::CustomFieldSerializer do
  let(:store) { @default_store }
  let(:product) { create(:product) }
  let(:custom_field_definition) { create(:custom_field_definition, resource_type: 'Spree::Product') }
  let(:custom_field) { create(:custom_field, resource: product, custom_field_definition: custom_field_definition, value: 'test value') }
  let(:base_params) { { store: store, currency: 'USD' } }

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
  let(:store) { @default_store }
  let(:product) { create(:product) }
  let(:custom_field_definition) { create(:custom_field_definition, resource_type: 'Spree::Product', storefront_visible: false) }
  let(:custom_field) { create(:custom_field, resource: product, custom_field_definition: custom_field_definition, value: 'admin value') }
  let(:base_params) { { store: store, currency: 'USD' } }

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
      public_definition = create(:custom_field_definition, resource_type: 'Spree::Product')
      public_custom_field = create(:custom_field, resource: product, custom_field_definition: public_definition, value: 'public value')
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
    let(:address) { create(:address) }
    let(:public_definition) { create(:custom_field_definition, resource_type: 'Spree::Address') }
    let(:private_definition) { create(:custom_field_definition, :admin_only, resource_type: 'Spree::Address') }
    let(:expand_params) { base_params.merge(expand: ['custom_fields']) }

    before do
      create(:custom_field, resource: address, custom_field_definition: public_definition, value: 'public')
      create(:custom_field, resource: address, custom_field_definition: private_definition, value: 'private')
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
      order = create(:order, store: store)
      customer = create(:user)
      group = create(:order_group, :with_orders, store: store)
      { order => 'Spree::Order', group.orders.first => 'Spree::Order', customer => Spree.customer_class.name }.each do |record, resource_type|
        visible = create(:custom_field_definition, store: store, resource_type: resource_type)
        admin_only = create(:custom_field_definition, :admin_only, store: store, resource_type: resource_type)
        create(:custom_field, resource: record, custom_field_definition: visible, value: 'public')
        create(:custom_field, resource: record, custom_field_definition: admin_only, value: 'private')
      end

      expect(order.reload.event_payload_for('order.updated')['custom_fields'].pluck('value')).to eq(['public'])
      expect(customer.reload.event_payload_for('user.updated')['custom_fields'].pluck('value')).to eq(['public'])
      group_orders = group.reload.event_payload_for('order_group.completed')['orders']
      expect(group_orders.flat_map { |child| child['custom_fields'] }.pluck('value')).to eq(['public'])
    end

    # A payload is built in the language of the request that caused the event.
    it 'reads labels and text in that language in an event payload, falling back to the default language' do
      store.default_market.update!(supported_locales: 'en,de')
      order = create(:order, store: store)
      zone = create(:custom_field_definition, :choice_field, :for_order, store: store, label: 'Zone')
      note = create(:custom_field_definition, :for_order, store: store, key: 'note', label: 'Note')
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
      group = create(:order_group, :with_orders, store: store)
      order = group.orders.first
      line_item = create(:line_item, order: order)
      visible = create(:custom_field_definition, :for_line_item, store: store)
      admin_only = create(:custom_field_definition, :admin_only, store: store, resource_type: 'Spree::LineItem', key: 'packing_note')
      create(:custom_field, resource: line_item, custom_field_definition: visible, value: 'Anna')
      create(:custom_field, resource: line_item, custom_field_definition: admin_only, value: 'fragile')

      items = order.reload.event_payload_for('order.updated')['items']
      expect(items.flat_map { |item| item['custom_fields'] }.pluck('value')).to eq(['Anna'])
      group_items = group.reload.event_payload_for('order_group.completed')['orders'].flat_map { |child| child['items'] }
      expect(group_items.flat_map { |item| item['custom_fields'] }.pluck('value')).to eq(['Anna'])
    end
  end
end
