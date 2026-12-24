require 'spec_helper'

module Spree
  describe Tags::BulkRemove do
    use_record_fixtures :catalog

    let(:tag_names) { ['tag1', 'tag2', 'tag3'] }
    let(:products) { [spree_products(:shirt), spree_products(:cap), spree_products(:belt)] }
    let(:context) { 'tags' }

    describe '#call' do
      subject { described_class.call(tag_names: tag_names, records: products, context: context) }

      before do
        # Add tags to products initially
        Spree::Tags::BulkAdd.call(tag_names: tag_names, records: products, context: context)
      end

      it 'removes taggings for each product-tag pair' do
        expect { subject }.to change { ActsAsTaggableOn::Tagging.count }.by(-(products.size * tag_names.size))
      end

      it 'does not remove tags' do
        expect { subject }.not_to change { ActsAsTaggableOn::Tag.count }
      end

      it 'removes correct taggings' do
        subject
        products.each do |product|
          expect(product.tag_list_on(context)).to be_empty
        end
      end

      it 'keeps each tag\'s taggings count' do
        subject

        expect(ActsAsTaggableOn::Tag.pluck(:taggings_count)).to all(eq(0))
      end

      context 'when the tag names differ in letter case' do
        subject { described_class.call(tag_names: ['TAG1'], records: products, context: context) }

        it 'removes the matching tag' do
          subject

          products.each { |product| expect(product.reload.tag_list).to match_array(%w[tag2 tag3]) }
        end
      end

      it 'touches all products' do
        expect { subject }.to change { Spree::Product.where(id: products.pluck(:id)).pluck(:updated_at) }
      end
    end
  end
end
