require 'spec_helper'

RSpec.describe Spree::CollectionRule, type: :model do
  use_record_fixtures


  it_behaves_like 'type labels'

  let(:store) { @default_store }
  let(:collection) do
    Spree::Collection.create!(
      name: 'Automatic Collection 1',
      automatic: true,
      rules_match_policy: 'all',
      store: store
    )
  end

  describe 'automatic flag' do
    let(:manual) { Spree::Collection.create!(name: 'Collection 1', store: store) }

    it 'follows whether the collection has rules, claiming legacy memberships as hand-picked first' do
      legacy = Spree::ProductCollection.create!(
        product: spree_products(:shirt),
        source: 'manual',
        collection: manual
      ).tap { |row| row.update_columns(source: nil) }

      rule = Spree::CollectionRules::Tag.create!(collection: manual, value: 'sale')
      expect(manual.reload).to be_automatic
      expect(legacy.reload.source).to eq('manual')

      rule.destroy!
      expect(manual.reload).not_to be_automatic
    end

    it 'changes inside the transaction that changes the rules' do
      ApplicationRecord.transaction do
        rule = Spree::CollectionRules::Tag.create!(collection: manual, value: 'sale')
        expect(Spree::Collection.find(manual.id)).to be_automatic

        rule.destroy!
        expect(Spree::Collection.find(manual.id)).not_to be_automatic
      end
    end
  end

  describe '.types_listing' do
    it 'lists the relations and whether a value is needed for each type' do
      price = described_class.types_listing.find { |entry| entry[:type] == 'price' }
      in_stock = described_class.types_listing.find { |entry| entry[:type] == 'in_stock' }

      expect(price).to include(match_policies: %w[greater_than less_than], value_required: true)
      expect(in_stock).to include(value_required: false)
    end
  end

  describe '.reading' do
    it 'finds the rule types that read what changed about a product' do
      expect(described_class.reading(:prices)).to contain_exactly(Spree::CollectionRules::Price, Spree::CollectionRules::Sale)
      expect(described_class.reading(%w[stock tags])).to contain_exactly(Spree::CollectionRules::InStock, Spree::CollectionRules::Tag)
      expect(described_class.reading(:nothing_a_rule_reads)).to be_empty
    end

    it 'has every built-in rule type say what it reads' do
      undeclared = Rails.application.config.spree.collection_rules.select { |rule_type| rule_type.product_facts.empty? }

      expect(undeclared).to be_empty
    end

    it 'takes a rule type that declares nothing as reading everything' do
      custom = Class.new(Spree::CollectionRule)
      allow(Rails.application.config.spree).to receive(:collection_rules).and_return([Spree::CollectionRules::Tag, custom])

      expect(described_class.reading(:stock)).to eq([custom])
    end
  end

  describe 'validations' do
    it 'rejects an unknown match_policy' do
      rule = Spree::CollectionRules::Tag.new(collection: collection, value: 'sale', match_policy: 'nonsense')

      expect(rule).not_to be_valid
      expect(rule.errors[:match_policy]).to be_present
    end
  end

  describe 'regeneration' do
    it 'is queued once the rule commits, when a rule is created, changed or destroyed' do
      rule = nil
      expect { rule = Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale') }.
        to have_enqueued_job(Spree::Collections::RegenerateProductsJob).with(collection.id).once
      expect { rule.update!(value: 'new-sale') }.to have_enqueued_job(Spree::Collections::RegenerateProductsJob).once
      expect { rule.destroy! }.to have_enqueued_job(Spree::Collections::RegenerateProductsJob).once
    end

    it 'is not queued when the rule rolls back' do
      expect do
        ApplicationRecord.transaction do
          Spree::CollectionRules::Tag.create!(match_policy: 'is_equal_to', collection: collection, value: 'sale')
          raise ActiveRecord::Rollback
        end
      end.not_to have_enqueued_job(Spree::Collections::RegenerateProductsJob)
    end
  end
end
