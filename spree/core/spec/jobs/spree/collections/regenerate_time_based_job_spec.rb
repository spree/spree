require 'spec_helper'

module Spree
  RSpec.describe Collections::RegenerateTimeBasedJob do
    let(:store) { @default_store }
    let!(:collection) { create(:automatic_collection, store: store) }
    let!(:rule) { create(:available_on_collection_rule, :is_equal_to, collection: collection, value: 30) }
    let!(:product) { create(:product) }

    # Materialize membership while the product is fresh (within the 30-day window).
    before { Spree::Collections::RegenerateProducts.call(collection: collection) }

    it 'drops a product that has aged out of the window' do
      expect(collection.reload.products).to include(product)

      product.update_columns(created_at: 90.days.ago, available_on: 90.days.ago, updated_at: 90.days.ago)

      described_class.perform_now

      expect(collection.reload.products).not_to include(product)
    end

    context 'when another store has a time-based collection' do
      let(:other_store) { create(:store) }
      let!(:other_collection) { create(:automatic_collection, store: other_store) }

      before { create(:available_on_collection_rule, :is_equal_to, collection: other_collection, value: 30) }
      after { Spree::Config.store_scope_guard = nil }

      it 'regenerates each collection in the store that owns it' do
        Spree::Config.store_scope_guard = 'raise'
        regenerated = []
        allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules).and_wrap_original do |original|
          regenerated << [original.receiver, Spree::Current.store]
          original.call
        end

        allow(Rails.error).to receive(:report)

        described_class.perform_now

        expect(regenerated).to contain_exactly([collection, store], [other_collection, other_store])
        expect(Rails.error).not_to have_received(:report)
      end

      # Stubs the collection, not RegenerateProducts.call: rspec-mocks cannot
      # restore a class method a prepended ServiceModule defines.
      it 'regenerates the other collections, then fails with the error of the one that failed' do
        failure = ArgumentError.new('Invalid Timezone: Asia/Calcutta')
        regenerated = []
        allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules).and_wrap_original do |original, **kwargs|
          raise failure if original.receiver == other_collection

          regenerated << original.receiver
          original.call(**kwargs)
        end

        expect { described_class.new.perform }.to raise_error(failure)
        expect(regenerated).to contain_exactly(collection)
      end

      it 'reports every failure after the first, which fails the job' do
        allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules).and_wrap_original do |original|
          raise ArgumentError, "broken #{original.receiver.id}"
        end
        allow(Rails.error).to receive(:report)

        expect { described_class.new.perform }.to raise_error(ArgumentError, /broken/)
        expect(Rails.error).to have_received(:report).once.with(
          an_instance_of(ArgumentError), hash_including(handled: true, context: hash_including(:collection_id))
        )
      end

      it 'reports an earlier failure before a transient error ends the sweep' do
        failure = ArgumentError.new('broken')
        first = nil
        allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules).and_wrap_original do |original|
          first ||= original.receiver
          raise(original.receiver == first ? failure : ActiveRecord::Deadlocked)
        end
        allow(Rails.error).to receive(:report)

        expect { described_class.new.perform }.to raise_error(ActiveRecord::Deadlocked)
        expect(Rails.error).to have_received(:report).once.with(failure, hash_including(handled: false))
      end

      [ActiveRecord::ConnectionNotEstablished, ActiveRecord::StatementInvalid].each do |load_error|
        it "reports an earlier failure when loading the next store raises #{load_error}" do
          failure = ArgumentError.new('broken')
          allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules).and_raise(failure)
          stores = 0
          allow_any_instance_of(described_class).to receive(:each_store_of).and_wrap_original do |original, records, &block|
            original.call(records) do |collections|
              stores += 1
              raise load_error if stores > 1

              block.call(collections)
            end
          end
          allow(Rails.error).to receive(:report)

          expect { described_class.new.perform }.to raise_error(load_error)
          expect(Rails.error).to have_received(:report).once.with(failure, hash_including(handled: false))
        end
      end

      [ActiveRecord::Deadlocked, ActiveRecord::RecordNotFound].each do |error_class|
        it "ends the sweep at once on #{error_class} so BaseJob retries it" do
          calls = 0
          allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules) do
            calls += 1
            raise error_class
          end

          expect { described_class.new.perform }.to raise_error(error_class)
          expect(calls).to eq(1)
        end
      end
    end
  end
end
