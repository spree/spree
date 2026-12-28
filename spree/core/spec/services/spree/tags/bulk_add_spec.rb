require 'spec_helper'

module Spree
  describe Tags::BulkAdd do
    use_record_fixtures

    let(:tag_names) { ['tag1', 'tag2', 'tag3'] }
    let(:products) { [spree_products(:shirt), spree_products(:cap), spree_products(:belt)] }
    let(:context) { 'tags' }

    describe '#call' do
      subject { described_class.call(tag_names: tag_names, records: products, context: context) }

      it 'creates tags for each tag name' do
        expect { subject }.to change { ActsAsTaggableOn::Tag.count }.by(tag_names.size)
      end

      it 'creates taggings for each product-tag pair' do
        expect { subject }.to change { ActsAsTaggableOn::Tagging.count }.by(products.size * tag_names.size)
      end

      it 'assigns correct attributes to taggings' do
        subject
        taggings = ActsAsTaggableOn::Tagging.last(products.size * tag_names.size)

        taggings.each do |tagging|
          expect(tagging.taggable_type).to eq('Spree::Product')
          expect(products.pluck(:id)).to include(tagging.taggable_id)
          expect(tag_names).to include(tagging.tag.name)
          expect(tagging.context).to eq(context)
          expect(tagging.tenant).to eq(tagging.taggable.store_id.to_s)
        end
      end

      it 'touches all products' do
        expect { subject }.to change { Spree::Product.where(id: products.pluck(:id)).pluck(:updated_at) }
      end

      context 'when the records have no tenant' do
        let(:products) { [spree_customers(:jane), spree_customers(:sam)].each { |customer| customer.update_column(:store_id, nil) } }

        it 'leaves the tagging tenant empty' do
          subject

          expect(ActsAsTaggableOn::Tagging.where(taggable: products).pluck(:tenant)).to all(be_nil)
        end
      end

      context 'when tag names are duplicated or have extra spaces' do
        let(:tag_names) { ['tag1', ' tag2 ', 'tag1', 'tag3'] }

        it 'creates unique tags without extra spaces' do
          expect { subject }.to change { ActsAsTaggableOn::Tag.count }.by(3)
          expect(ActsAsTaggableOn::Tag.pluck(:name)).to match_array(['tag1', 'tag2', 'tag3'])
        end
      end

      context 'when a record already has one of the tags' do
        let(:tagged_product) { spree_products(:shirt).tap { |product| product.update!(tag_list: ['tag1']) } }
        let(:products) { [tagged_product, spree_products(:scarf)] }
        let(:tag_names) { ['tag1'] }

        it 'keeps a single tagging per record and tag, however often it runs' do
          2.times { described_class.call(tag_names: tag_names, records: products, context: context) }

          tag = ActsAsTaggableOn::Tag.find_by!(name: 'tag1')
          products.each do |product|
            expect(ActsAsTaggableOn::Tagging.where(taggable: product, tag: tag, context: context).count).to eq(1)
          end
        end
      end

      context 'when a tag exists in another letter case' do
        let!(:existing_tag) { ActsAsTaggableOn::Tag.create!(name: 'sale') }
        let(:tag_names) { %w[Sale SALE] }

        it 'reuses the existing tag instead of creating a new one' do
          expect { subject }.not_to change { ActsAsTaggableOn::Tag.count }

          products.each { |product| expect(product.reload.tag_list).to eq(['sale']) }
        end
      end

      context 'when a tag name is too long to save' do
        let(:tag_names) { ['a' * 256, 'tag1'] }

        it 'tags the records with the valid names only' do
          subject

          expect(ActsAsTaggableOn::Tagging.where(tag_id: nil)).to be_empty
          products.each { |product| expect(product.reload.tag_list).to eq(['tag1']) }
        end
      end

      it 'keeps each tag\'s taggings count' do
        subject
        subject

        expect(ActsAsTaggableOn::Tag.pluck(:taggings_count)).to all(eq(products.size))
      end

      context 'when the same name is stored in several letter cases' do
        let(:tag_names) { ['sale'] }

        before do
          # MySQL's default collation compares case-insensitively, so its unique
          # index can't hold both spellings, and the case cannot arise there.
          skip 'the tag name index is case-insensitive on MySQL' if ActiveRecord::Base.connection.adapter_name.match?(/mysql/i)

          ActsAsTaggableOn::Tag.create!(name: 'Sale')
          ActsAsTaggableOn::Tag.create!(name: 'sale')
        end

        it 'uses the tag spelled exactly as given' do
          subject

          products.each { |product| expect(product.reload.tag_list).to eq(['sale']) }
        end
      end

      context 'when no records are provided' do
        let(:products) { [] }

        it 'does not create any taggings' do
          expect { subject }.not_to change { ActsAsTaggableOn::Tagging.count }
        end
      end

      context 'when no tag names are provided' do
        let(:tag_names) { [] }

        it 'does not create any tags or taggings' do
          expect { subject }.not_to change { ActsAsTaggableOn::Tag.count }
          expect { subject }.not_to change { ActsAsTaggableOn::Tagging.count }
        end
      end
    end
  end
end
