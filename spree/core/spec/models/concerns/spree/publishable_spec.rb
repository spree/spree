# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Publishable, events: true do
  use_record_fixtures

  before do
    Spree::Events.reset!
  end

  after do
    Spree::Events.reset!
  end

  let(:v3_serializer_class) do
    Class.new do
      def initialize(resource, params: {})
        @resource = resource
        @params = params
      end

      def to_h
        { 'id' => 'test_prefix_1', 'name' => @resource.name }
      end
    end
  end

  let(:publishable_class) do
    Class.new(Spree::Base) do
      self.table_name = 'spree_products'

      include Spree::Publishable
      publishes_event :custom
    end
  end

  let(:instance) { publishable_class.new(id: 1, name: 'Test Product', updated_at: Time.current) }

  describe '#publish_event' do
    before do
      stub_const('Spree::TestProduct', publishable_class)
      stub_const('Spree::Api::V3::TestProductSerializer', v3_serializer_class)
    end

    it 'publishes an event with the model payload' do
      received_event = nil
      Spree::Events.subscribe('test_product.custom', async: false) { |e| received_event = e }
      Spree::Events.activate!

      instance.publish_event('test_product.custom')

      expect(received_event).to be_present
      expect(received_event.name).to eq('test_product.custom')
      expect(received_event.payload['id']).to eq('test_prefix_1')
      expect(received_event.payload['name']).to eq('Test Product')
    end

    it 'allows custom payload' do
      received_event = nil
      Spree::Events.subscribe('test_product.custom', async: false) { |e| received_event = e }
      Spree::Events.activate!

      instance.publish_event('test_product.custom', { custom: 'data' })

      expect(received_event.payload).to eq({ 'custom' => 'data' })
    end

    it 'does not publish when events are disabled' do
      received = false
      Spree::Events.subscribe('test_product.custom', async: false) { received = true }
      Spree::Events.activate!

      Spree::Events.disable do
        instance.publish_event('test_product.custom')
      end

      expect(received).to be false
    end

    it 'refuses an event no model declared, even while events are disabled' do
      Spree::Events.disable do
        expect { instance.publish_event('test_product.undeclared') }
          .to raise_error(Spree::Events::UndeclaredEventError, /test_product\.undeclared/)
      end
    end
  end

  describe '#event_payload' do
    context 'when a V3 serializer exists' do
      before do
        stub_const('Spree::TestProduct', publishable_class)
        stub_const('Spree::Api::V3::TestProductSerializer', v3_serializer_class)
      end

      it 'uses the V3 serializer' do
        payload = instance.event_payload

        expect(payload).to eq({ 'id' => 'test_prefix_1', 'name' => 'Test Product' })
      end
    end

    context 'when no serializer exists' do
      before do
        publishable_class.has_prefix_id :noserial
        stub_const('Spree::NoSerializer', publishable_class)
      end

      it 'returns minimal fallback payload with id, created_at, updated_at' do
        now = Time.current
        instance = publishable_class.new(id: 1, name: 'Test', created_at: now, updated_at: now)

        payload = instance.event_payload

        expect(payload[:id]).to eq(publishable_class.prefixed_id_for(1))
        expect(payload[:id]).to start_with('noserial_')
        expect(payload[:created_at]).to eq(now.iso8601)
        expect(payload[:updated_at]).to eq(now.iso8601)
        expect(payload).not_to have_key(:name)
      end
    end
  end

  describe '#event_serializer_class' do
    context 'when V3 serializer exists by convention' do
      before do
        stub_const('Spree::TestProduct', publishable_class)
        stub_const('Spree::Api::V3::TestProductSerializer', v3_serializer_class)
      end

      it 'returns the serializer class' do
        expect(instance.event_serializer_class).to eq(v3_serializer_class)
      end
    end

    context 'when no V3 serializer exists' do
      before do
        stub_const('Spree::NoSerializer', publishable_class)
      end

      it 'returns nil' do
        expect(instance.event_serializer_class).to be_nil
      end
    end

    context 'with STI hierarchy walking' do
      let(:parent_class) do
        Class.new(Spree::Base) do
          self.table_name = 'spree_products'
          include Spree::Publishable
        end
      end

      let(:child_class) do
        Class.new(parent_class) do
          self.table_name = 'spree_products'
        end
      end

      it 'resolves via parent class when child has no serializer' do
        stub_const('Spree::ParentModel', parent_class)
        stub_const('Spree::ChildModel', child_class)
        stub_const('Spree::Api::V3::ParentModelSerializer', v3_serializer_class)

        instance = child_class.new(id: 1)
        expect(instance.event_serializer_class).to eq(v3_serializer_class)
      end
    end

    context 'with anonymous class' do
      it 'returns nil' do
        anon_class = Class.new(Spree::Base) do
          self.table_name = 'spree_products'
          include Spree::Publishable
        end

        instance = anon_class.new(id: 1)
        expect(instance.event_serializer_class).to be_nil
      end
    end
  end

  describe '#event_serializer_params' do
    before do
      stub_const('Spree::TestProduct', publishable_class)
    end

    it 'returns a hash with required keys' do
      params = instance.send(:event_serializer_params)

      expect(params).to include(:store, :currency, :user, :locale, :includes)
      expect(params[:user]).to be_nil
      expect(params[:locale]).to be_nil
      expect(params[:includes]).to eq([])
      expect(params[:expand]).to eq([])
    end

    it 'expands what the model asks every payload to carry' do
      publishable_class.event_payload_expands = %w[custom_fields]

      expect(instance.send(:event_serializer_params)[:expand]).to eq(%w[custom_fields])
    end

    context 'when resource has a store method' do
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        )
      end

      it 'uses the resource store' do
        allow(instance).to receive(:store).and_return(store)
        params = instance.send(:event_serializer_params)

        expect(params[:store]).to eq(store)
      end
    end

    context 'when resource does not have a store method' do
      it 'falls back to Spree::Current.store' do
        current_store = Spree::Store.new(
          name: 'Other Store 2',
          code: 'other-2',
          url: 'other2.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        )
        allow(Spree::Current).to receive(:store).and_return(current_store)
        params = instance.send(:event_serializer_params)

        expect(params[:store]).to eq(current_store)
      end
    end
  end

  describe '#event_prefix' do
    before do
      stub_const('Spree::TestProduct', publishable_class)
    end

    it 'returns the model name element' do
      instance = Spree::TestProduct.new

      expect(instance.event_prefix).to eq('test_product')
    end
  end

  describe '.publishes_lifecycle_events' do
    let(:lifecycle_class) do
      Class.new(Spree::Base) do
        self.table_name = 'spree_products'

        include Spree::Publishable
        publishes_lifecycle_events
      end
    end

    before do
      stub_const('Spree::TestProduct', lifecycle_class)
    end

    # Note: These specs use ApplicationRecord directly to test Publishable in isolation
    # since Spree::Base now has lifecycle events enabled by default
    context 'with only option' do
      let(:limited_class) do
        Class.new(ApplicationRecord) do
          self.table_name = 'spree_products'

          include Spree::Publishable
          publishes_lifecycle_events only: [:create]
        end
      end

      it 'only registers specified callbacks' do
        expect(limited_class._commit_callbacks.map(&:filter)).to include(:publish_create_event)
        expect(limited_class._commit_callbacks.map(&:filter)).not_to include(:publish_update_event)
        expect(limited_class._commit_callbacks.map(&:filter)).not_to include(:publish_delete_event)
      end
    end

    context 'with except option' do
      let(:except_class) do
        Class.new(ApplicationRecord) do
          self.table_name = 'spree_products'

          include Spree::Publishable
          publishes_lifecycle_events except: [:update]
        end
      end

      it 'excludes specified callbacks' do
        expect(except_class._commit_callbacks.map(&:filter)).to include(:publish_create_event)
        expect(except_class._commit_callbacks.map(&:filter)).not_to include(:publish_update_event)
        expect(except_class._commit_callbacks.map(&:filter)).to include(:publish_delete_event)
      end
    end

    context 'with skip_lifecycle_events' do
      let(:skipped_class) do
        Class.new(Spree::Base) do
          self.table_name = 'spree_products'
          skip_lifecycle_events
        end
      end

      it 'disables event publishing for the model' do
        expect(skipped_class.publish_events).to be false
      end
    end

    context 'on touch' do
      let!(:product) { spree_products(:shirt) }

      it 'does not publish an update event for a touch-only save' do
        received = false
        Spree::Events.subscribe('product.updated', async: false) { received = true }
        Spree::Events.activate!

        product.touch

        expect(received).to be false
      end

      it 'still publishes an update event for a real attribute change' do
        received = false
        Spree::Events.subscribe('product.updated', async: false) { received = true }
        Spree::Events.activate!

        product.update!(name: 'Renamed')

        expect(received).to be true
      end
    end

    context 'within Spree::Events.disable_lifecycle' do
      let(:product) { spree_products(:shirt) }

      before { Spree::Events.catalog.declare(Spree::Product, :custom) }

      it 'suppresses lifecycle events but lets explicit events through' do
        lifecycle_received = false
        explicit_received = false
        Spree::Events.subscribe('product.updated', async: false) { lifecycle_received = true }
        Spree::Events.subscribe('product.custom', async: false) { explicit_received = true }
        Spree::Events.activate!

        Spree::Events.disable_lifecycle do
          product.update!(name: 'Renamed')
          product.publish_event('product.custom')
        end

        expect(lifecycle_received).to be false
        expect(explicit_received).to be true
      end
    end

    # A default record created in its parent's after_create commits with the
    # parent, after the block that silenced it has ended.
    context 'when the silenced write commits after the block ends' do
      let!(:product) { spree_products(:shirt) }

      it 'does not publish for a record written only while events were off' do
        received = false
        Spree::Events.subscribe('product.updated', async: false) { received = true }
        Spree::Events.activate!

        ApplicationRecord.transaction do
          Spree::Events.disable { product.update!(name: 'Renamed') }
        end

        expect(received).to be false
      end

      it 'publishes when the same transaction also wrote it with events on' do
        received = false
        Spree::Events.subscribe('product.updated', async: false) { received = true }
        Spree::Events.activate!

        ApplicationRecord.transaction do
          Spree::Events.disable { product.update!(name: 'Renamed') }
          product.update!(name: 'Renamed again')
        end

        expect(received).to be true
      end

      it 'does not publish a silenced destroy after an update made with events on' do
        received = false
        Spree::Events.subscribe('product.deleted', async: false) { received = true }
        Spree::Events.activate!

        ApplicationRecord.transaction do
          product.update!(name: 'Renamed')
          Spree::Events.disable { product.destroy! }
        end

        expect(received).to be false
      end

      it 'publishes a later write made with events on' do
        received = false
        Spree::Events.subscribe('product.updated', async: false) { received = true }
        Spree::Events.activate!

        Spree::Events.disable { product.update!(name: 'Renamed') }
        product.update!(name: 'Renamed again')

        expect(received).to be true
      end
    end
  end

  describe '.event_prefix' do
    before do
      stub_const('Spree::OrderLineItem', publishable_class)
    end

    it 'derives from model name' do
      expect(Spree::OrderLineItem.event_prefix).to eq('order_line_item')
    end
  end

  describe 'the context a payload is built in' do
    let(:other_store) { spree_stores(:other) }
    let(:product) { spree_products(:elsewhere) }

    before do
      expect(other_store.id).not_to eq(Spree::Store.default.id)
      Spree::Store.where(id: other_store.id).update_all(default_currency: 'EUR')
      other_store.default_market&.update_columns(currency: 'EUR')
      Spree::Current.reset
      Spree::Current.store = nil
    end

    it 'resolves the serializer params from the store the event belongs to' do
      params = product.send(:in_event_store) { product.send(:event_serializer_params) }

      expect(params[:store].id).to eq(other_store.id)
      expect(params[:currency]).to eq('EUR')
    end

    it 'leaves the ambient context untouched afterwards' do
      product.send(:in_event_store) { nil }

      expect(Spree::Current.store.id).to eq(Spree::Store.default.id)
    end
  end
end
