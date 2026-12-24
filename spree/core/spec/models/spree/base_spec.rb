require 'spec_helper'

describe Spree::Base do
  use_record_fixtures

  describe '.api_type' do
    it { expect(Spree::FulfillmentItem.api_type).to eq('fulfillment_item') }
    it { expect(Spree::Address.api_type).to eq('address') }
  end

  describe '.api_type_for' do
    # Serializers read the STI column rather than `record.class`, so a row
    # loaded through the base class still reports its real type.
    it 'resolves a registered STI type without instantiating it' do
      expect(Spree::Export.api_type_for('Spree::Exports::Orders')).to eq('orders')
      expect(Spree::Import.api_type_for('Spree::Imports::ProductTranslations')).to eq('product_translations')
    end

    it 'falls back to the class itself when the column is blank' do
      expect(Spree::Export.api_type_for(nil)).to eq('export')
      expect(Spree::Export.api_type_for('')).to eq('export')
    end

    # A row written by an extension that is no longer installed must not be
    # constantized, nor sent as a class name.
    it 'shortens an unregistered value without constantizing it' do
      expect(Spree::Export.api_type_for('Spree::Exports::Gone')).to eq('gone')
    end

    it 'shortens on a class with no type registry' do
      expect(Spree::Address.api_type_for('Spree::Whatever')).to eq('whatever')
    end
  end

  describe '.class_name_for_api_type' do
    it 'resolves a shorthand to its registered subclass' do
      expect(Spree::Export.class_name_for_api_type('orders')).to eq('Spree::Exports::Orders')
      expect(Spree::PromotionRule.class_name_for_api_type('currency')).to eq('Spree::Promotion::Rules::Currency')
    end

    it 'rejects a class name and an unknown shorthand' do
      expect(Spree::Export.class_name_for_api_type('Spree::Exports::Orders')).to be_nil
      expect(Spree::Export.class_name_for_api_type('nope')).to be_nil
      expect(Spree::Address.class_name_for_api_type('address')).to be_nil
    end
  end

  describe '.polymorphic_type_for' do
    it 'resolves against the given candidates' do
      expect(described_class.polymorphic_type_for('order', [Spree::Product, Spree::Order])).to eq('Spree::Order')
      expect(described_class.polymorphic_type_for('variant', [Spree::Product])).to be_nil
    end

    it 'falls back to the Spree model of that name and the configured user classes' do
      expect(described_class.polymorphic_type_for('purchase_order')).to eq('Spree::PurchaseOrder')
      expect(described_class.polymorphic_type_for('customer')).to eq(Spree.customer_class.to_s)
    end

    context "with a host app's own customer class" do
      before { allow(Spree).to receive(:customer_class).with(constantize: false).and_return('User') }

      it 'still names it `customer`, both ways' do
        expect(described_class.polymorphic_api_type('User')).to eq('customer')
        expect(described_class.polymorphic_type_for('customer')).to eq('User')
      end
    end

    it 'rejects anything that is not a shorthand' do
      expect(described_class.polymorphic_type_for('Spree::Product')).to be_nil
      expect(described_class.polymorphic_type_for('')).to be_nil
    end
  end

  describe '#api_value_for' do
    let(:custom_field) { Spree::CustomField.new(resource_type: 'Spree::Product') }

    it 'reports a foreign key as the prefixed id of the record it points at' do
      expect(custom_field.api_value_for(:custom_field_definition_id, 5)).to eq(Spree::CustomFieldDefinition.prefixed_id_for(5))
    end

    it 'reports both halves of a polymorphic reference the way the API writes them' do
      expect(custom_field.api_value_for(:resource_id, 5)).to eq(Spree::Product.prefixed_id_for(5))
      expect(custom_field.api_value_for(:resource_type, 'Spree::Product')).to eq('product')
    end

    it 'reports an STI type by its short name' do
      rule = Spree::Promotion::Rules::Currency.new

      expect(rule.api_value_for(:type, 'Spree::Promotion::Rules::Currency')).to eq('currency')
    end

    it 'reports a column the model declares through api_type_resolver by its short name' do
      expect(Spree::CustomFieldDefinition.new.api_value_for(:resource_type, 'Spree::Product')).to eq('product')
    end

    it 'answers nil for a key with no prefixed form' do
      expect(custom_field.api_value_for(:custom_field_definition_id, -1)).to be_nil
    end

    it 'returns any other value unchanged' do
      expect(custom_field.api_value_for(:value, 'wool')).to eq('wool')
    end
  end

  describe '.json_api_type' do
    # Backwards-compatible alias retained for extensions that still call
    # the old name; must delegate so subclass overrides (e.g.
    # `Spree::Gateway.api_type`) propagate.
    it 'honors subclass overrides of .api_type' do
      klass = Class.new(Spree::Base) do
        def self.api_type
          'overridden'
        end
      end

      expect(klass.json_api_type).to eq('overridden')
    end
  end

  describe '.json_api_columns' do
    it 'skips sensitive data' do
      expect(Spree.customer_class.json_api_columns).not_to include('password')
      expect(Spree.customer_class.json_api_columns).to include('email')
    end

    it { expect(Spree::Address.json_api_columns).to contain_exactly('address1', 'address2', 'alternative_phone', 'city', 'company', 'country_code', 'created_at', 'deleted_at', 'first_name', 'label', 'last_name', 'phone', 'postal_code', 'state_code', 'state_name', 'updated_at', 'metadata', 'quick_checkout', 'latitude', 'longitude') }
  end

  describe '.json_api_permitted_attributes' do
    it { expect(Spree::Address.json_api_permitted_attributes).to contain_exactly('first_name', 'last_name', 'address1', 'address2', 'city', 'postal_code', 'phone', 'country_code', 'state_code', 'state_name', 'alternative_phone', 'company', 'country_id', 'state_id', 'created_at', 'updated_at', 'owner_id', 'owner_type', 'deleted_at', 'label', 'metadata', 'quick_checkout', 'latitude', 'longitude') }
  end

  describe '.additional_permitted_attributes' do
    it 'defaults to an empty list' do
      expect(Spree::Product.additional_permitted_attributes).to eq([])
    end

    it 'is inherited by the STI rule base classes that used to define their own' do
      expect(Spree::PromotionRule.additional_permitted_attributes).to eq([])
      expect(Spree::PromotionAction.additional_permitted_attributes).to eq([])
      expect(Spree::DeliveryMethodRule.additional_permitted_attributes).to eq([])
      expect(Spree::CommissionRule.additional_permitted_attributes).to eq([])
    end

    it 'lets a subclass declare its own without affecting siblings' do
      expect(Spree::Promotion::Rules::Product.additional_permitted_attributes).to eq([product_ids: []])
      expect(Spree::PromotionRule.additional_permitted_attributes).to eq([])
    end

    # The documented extension contract: append from an initializer.
    context 'when an extension appends to it' do
      around do |example|
        original = Spree::Product.additional_permitted_attributes
        example.run
        Spree::Product.additional_permitted_attributes = original
      end

      it 'adds the attribute without touching other models' do
        Spree::Product.additional_permitted_attributes += [:brand_id]

        expect(Spree::Product.additional_permitted_attributes).to eq([:brand_id])
        expect(Spree::Variant.additional_permitted_attributes).to eq([])
        expect(Spree::Base.additional_permitted_attributes).to eq([])
      end

      it 'accumulates across extensions rather than replacing' do
        Spree::Product.additional_permitted_attributes += [:brand_id]
        Spree::Product.additional_permitted_attributes += [{ region_ids: [] }]

        expect(Spree::Product.additional_permitted_attributes).to eq([:brand_id, { region_ids: [] }])
      end
    end
  end

  describe 'preference defaults on load' do
    let(:store) { spree_stores(:other) }

    it 'backfills preferences added since the record was last saved, without marking the record changed' do
      store.update_column(:preferences, store.preferences.except(:timezone, :install_id))

      loaded = Spree::Store.find(store.id)

      expect(loaded.preferences[:timezone]).to eq(loaded.preference_default(:timezone))
      expect(loaded).not_to be_changed
      expect { loaded.with_lock { nil } }.not_to raise_error
    end

    # `preferences` is a YAML-serialized Hash, so the dirty check compares the
    # serialized string: re-writing the attribute with the same values in a
    # different key order still counts as a change, and `with_lock` refuses a
    # record with unpersisted changes.
    it 'leaves a record clean when the stored preferences only differ in key order' do
      store.update_column(:preferences, store.preferences.to_a.reverse.to_h)

      loaded = Spree::Store.find(store.id)

      expect(loaded).not_to be_changed
      expect { loaded.with_lock { nil } }.not_to raise_error
    end
  end

  describe '.for_store' do
    let(:store) { @default_store }

    it 'reads through the association the store has for the model' do
      expect(Spree::Product.for_store(store).to_sql).to eq(store.products.to_sql)
    end

    # A model the store cannot reach answers nothing: widening to every
    # store's rows is how a cross-store read goes unnoticed.
    it 'answers nothing for a model the store has no association for' do
      expect(Spree::Zone.for_store(store)).to be_none
    end
  end

  describe '.reset_counters_in_bulk' do
    let(:store) { @default_store }
    let(:collections) { Array.new(2) { Spree::Collection.create!(name: "Collection #{SecureRandom.hex(3)}", store: store) } }
    let(:products) { spree_products(:shirt, :cap, :belt) }

    before do
      Spree::ProductCollection.insert_all([
        { collection_id: collections.first.id, product_id: products.first.id, position: 1 },
        { collection_id: collections.first.id, product_id: products.second.id, position: 2 },
        { collection_id: collections.second.id, product_id: products.first.id, position: 1 }
      ])
      Spree::Product.where(id: products.map(&:id)).update_all(collections_count: 9)
    end

    it 'recounts each record from its own rows, including the ones with none' do
      Spree::Product.reset_counters_in_bulk(products.map(&:id), :product_collections)

      expect(products.map { |product| product.reload.collections_count }).to eq([2, 1, 0])
    end

    it 'reads the counter column from the other side of the association' do
      Spree::Collection.reset_counters_in_bulk(collections.map(&:id), :product_collections)

      expect(collections.map { |collection| collection.reload.products_count }).to eq([2, 1])
    end
  end
end
