# frozen_string_literal: true

# Define `new_record` in the including group: an unsaved, valid record.
#
# @param factory [Symbol] @deprecated the record's factory, used when there is no `new_record`
# @param event_prefix [String] defaults to the one of the described class
shared_examples_for 'lifecycle events' do |factory: nil, event_prefix: nil|
  let(:lifecycle_factory) { factory || described_class.name.demodulize.underscore.to_sym }
  let(:lifecycle_record) { respond_to?(:new_record) ? new_record.tap(&:save!) : FactoryBot.create(lifecycle_factory) }
  let(:lifecycle_event_prefix) { event_prefix || described_class.event_prefix }

  describe 'lifecycle events', events: true do
    describe "#{described_class.event_prefix}.created" do
      it 'publishes created event when record is created' do
        record = respond_to?(:new_record) ? new_record : FactoryBot.build(lifecycle_factory)
        expect(record).to receive(:publish_event).with("#{lifecycle_event_prefix}.created")
        allow(record).to receive(:publish_event).with(anything)

        record.save!
      end
    end

    describe "#{described_class.event_prefix}.updated" do
      it 'publishes updated event when record is updated' do
        record = lifecycle_record
        expect(record).to receive(:publish_event).with("#{lifecycle_event_prefix}.updated")
        allow(record).to receive(:publish_event).with(anything)

        # update_attribute, not update!: Spree::Fulfillment#update! shadows the
        # Active Record method with the legacy state-recalculation API.
        record.update_attribute(:updated_at, 1.minute.from_now)
      end

      it 'does not publish updated event on a bare touch' do
        record = lifecycle_record
        expect(record).not_to receive(:publish_event).with("#{lifecycle_event_prefix}.updated")
        allow(record).to receive(:publish_event).with(anything)

        record.touch
      end
    end

    describe "#{described_class.event_prefix}.deleted" do
      it 'publishes deleted event when record is deleted' do
        record = lifecycle_record
        allow(record).to receive(:publish_event).with(anything)
        # Legacy delete twins (renamed models) also pass a payload — allow them
        # without weakening the assertion below, which is declared last so it wins.
        allow(record).to receive(:publish_event).with(
          satisfy { |name| name != "#{lifecycle_event_prefix}.deleted" }, anything
        )
        expect(record).to receive(:publish_event).with("#{lifecycle_event_prefix}.deleted", kind_of(Hash))

        record.destroy!
      end
    end
  end
end
