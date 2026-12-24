require 'spec_helper'

RSpec.describe Spree::Images::MigrateProductMediaJob, type: :job do
  use_record_fixtures

  subject { described_class.perform_now(product.id) }

  describe '#perform' do
    context 'with master-pinned assets' do
      let!(:product) { spree_products(:shirt) }
      let!(:asset)   do
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          viewable: product.default_variant
        )
      end

      it 'moves master-pinned assets to the product' do
        expect { subject }
          .to change { asset.reload.viewable_type }.from('Spree::Variant').to('Spree::Product')

        expect(asset.reload.viewable_id).to eq(product.id)
      end

      it 'does not create VariantMedia rows for master-pinned assets' do
        expect { subject }.not_to change(Spree::VariantMedia, :count)
      end

      it 'updates media_count' do
        subject
        expect(product.reload.media_count).to eq(1)
      end

      it 'updates primary_media_id' do
        subject
        expect(product.reload.primary_media_id).to eq(asset.id)
      end
    end

    context 'with non-master variant-pinned assets' do
      let!(:product) { spree_products(:shirt) }
      let!(:variant) { Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
      let!(:asset)   { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

      it 'moves the asset to the product and creates a VariantMedia row' do
        expect { subject }
          .to change { asset.reload.viewable_type }.from('Spree::Variant').to('Spree::Product')
          .and change(Spree::VariantMedia, :count).by(1)

        link = Spree::VariantMedia.find_by(variant_id: variant.id, media_id: asset.id)
        expect(link).to be_present
      end

      it 'links each variant-pinned asset to its original variant' do
        other_variant = Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
        other_asset   = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: other_variant)

        subject

        expect(Spree::VariantMedia.where(asset: asset).pluck(:variant_id)).to eq([variant.id])
        expect(Spree::VariantMedia.where(asset: other_asset).pluck(:variant_id)).to eq([other_variant.id])
      end

      it 'refreshes primary_media_id on the linked variant' do
        # update_all + upsert_all skip callbacks; the job must trigger
        # update_thumbnail! explicitly so the variants matrix shows distinct
        # thumbnails after migration.
        subject
        expect(variant.reload.primary_media_id).to eq(asset.id)
      end

      it 'does not duplicate assets even when historical line items exist' do
        Spree::LineItem.create!(order: spree_orders(:empty), quantity: 1, price: 10, variant: variant)
        expect { subject }.not_to change(Spree::Media, :count)
      end
    end

    context 'with mixed master + non-master assets' do
      let!(:product) { spree_products(:shirt) }
      let!(:variant) do
        Spree::Variant.create!(
          sku: 'SKU-3',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product
        )
      end
      let!(:master_asset) do
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          viewable: product.default_variant
        )
      end
      let!(:variant_asset) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

      it 'moves both, but only creates a join row for the non-master one' do
        expect { subject }
          .to change(Spree::VariantMedia, :count).by(1)

        expect(master_asset.reload.viewable).to eq(product)
        expect(variant_asset.reload.viewable).to eq(product)
        expect(Spree::VariantMedia.find_by(media_id: variant_asset.id, variant_id: variant.id)).to be_present
        expect(Spree::VariantMedia.where(media_id: master_asset.id)).to be_empty
      end
    end

    context 'when a variant link cannot be written' do
      let(:product) { spree_products(:shirt) }
      let(:variant) { Spree::Variant.create!(sku: 'SKU-4', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
      let!(:asset)  { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

      before { allow(Spree::VariantMedia).to receive(:upsert_all).and_raise(ActiveRecord::Deadlocked) }

      # A moved asset no longer names its variant, so a later run could not
      # find it to write the link.
      it 'leaves the asset on its variant for the next run' do
        expect { described_class.new.perform(product.id) }.to raise_error(ActiveRecord::Deadlocked)

        expect(asset.reload).to have_attributes(viewable_type: 'Spree::Variant', viewable_id: variant.id)
      end
    end

    context 'idempotency' do
      let!(:product) { spree_products(:shirt) }
      let!(:variant) { Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
      let!(:asset)   { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

      it 're-running the job is a no-op once everything is migrated' do
        described_class.perform_now(product.id)

        expect { described_class.perform_now(product.id) }.not_to change(Spree::VariantMedia, :count)
        expect(Spree::Media.count).to eq(1)
      end
    end

    context 'when there is nothing to migrate' do
      let!(:product) { spree_products(:shirt) }

      it 'is a no-op for asset counts' do
        expect { subject }.not_to change(Spree::Media, :count)
      end

      it 'is a no-op for VariantMedia counts' do
        expect { subject }.not_to change(Spree::VariantMedia, :count)
      end

      it 'does not touch counter caches when nothing changed' do
        expect { subject }.not_to change { product.reload.updated_at }
      end
    end

    context 'when the product has been deleted' do
      let!(:product) { spree_products(:shirt) }

      before { product.destroy }

      it 'returns without raising' do
        expect { described_class.perform_now(product.id) }.not_to raise_error
      end
    end

    context 'queueing' do
      let(:product) { spree_products(:shirt) }

      it 'enqueues on the images queue' do
        expect { described_class.perform_later(product.id) }
          .to have_enqueued_job(described_class).on_queue(Spree.queues.images)
      end
    end
  end
end
