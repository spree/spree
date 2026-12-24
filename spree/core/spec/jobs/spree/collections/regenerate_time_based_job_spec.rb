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

        described_class.perform_now

        expect(regenerated).to contain_exactly([collection, store], [other_collection, other_store])
      end
    end
  end
end
