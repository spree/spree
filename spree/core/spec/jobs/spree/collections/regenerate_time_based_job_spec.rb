require 'spec_helper'

module Spree
  RSpec.describe Collections::RegenerateTimeBasedJob do
    use_record_fixtures

    let(:store) { @default_store }
    let!(:collection) do
      Spree::Collection.create!(
        name: 'Automatic Collection 1',
        automatic: true,
        rules_match_policy: 'all',
        store: store
      )
    end
    let!(:rule) { Spree::CollectionRules::AvailableOn.create!(collection: collection, value: 30, match_policy: 'is_equal_to') }
    let!(:product) { spree_products(:shirt) }

    # Materialize membership while the product is fresh (within the 30-day window).
    before { Spree::Collections::RegenerateProducts.call(collection: collection) }

    it 'drops a product that has aged out of the window' do
      expect(collection.reload.products).to include(product)

      product.update_columns(created_at: 90.days.ago, available_on: 90.days.ago, updated_at: 90.days.ago)

      described_class.perform_now

      expect(collection.reload.products).not_to include(product)
    end

    context 'when another store has a time-based collection' do
      let(:other_store) { spree_stores(:other) }
      let!(:other_collection) do
        Spree::Collection.create!(
          name: 'Automatic Collection 2',
          automatic: true,
          rules_match_policy: 'all',
          store: other_store
        )
      end

      before { Spree::CollectionRules::AvailableOn.create!(collection: other_collection, value: 30, match_policy: 'is_equal_to') }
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
      it 'reports a failing collection at once, regenerates the others, then fails the job' do
        failure = ArgumentError.new('Invalid Timezone: Asia/Calcutta')
        regenerated = []
        allow_any_instance_of(Spree::Collection).to receive(:products_matching_rules).and_wrap_original do |original, **kwargs|
          raise failure if original.receiver == other_collection

          regenerated << original.receiver
          original.call(**kwargs)
        end
        allow(Rails.error).to receive(:report)

        expect { described_class.new.perform }.to raise_error(described_class::CollectionsFailed, /#{other_collection.id}/)
        expect(regenerated).to contain_exactly(collection)
        expect(Rails.error).to have_received(:report).once.with(
          failure, hash_including(handled: false, context: { collection_id: other_collection.id, store_id: other_store.id })
        )
      end

      it 'has reported an earlier failure when a later error ends the sweep' do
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
