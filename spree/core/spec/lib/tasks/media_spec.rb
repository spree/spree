require 'spec_helper'
require 'rake'

describe 'spree:media:migrate_master_images_to_product_media' do
  use_record_fixtures :catalog

  subject { Rake::Task[task_name] }

  let(:task_name) { 'spree:media:migrate_master_images_to_product_media' }

  # Load the rake file once for the whole describe block. Loading it inside `before`
  # would chain the task body with each example, so a single `invoke` would execute
  # the migration N times after N tests, creating duplicate rows.
  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'media.rake')
  end

  before { subject.reenable }

  context 'with products that need migration' do
    let!(:product_with_master_image)  { spree_products(:shirt) }
    let!(:product_with_variant_image) { spree_products(:cap) }
    let!(:variant)                    do
      Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product_with_variant_image
      )
    end
    let!(:clean_product) { spree_products(:belt) }
    let!(:master_image) do
      Spree::Media.create!(
        attachment: attachable_fixture('thinking-cat.jpg'),
        viewable: product_with_master_image.default_variant
      )
    end
    let!(:variant_image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

    # The next upgrade step deletes master variants, so a move left to a
    # worker that has not run yet loses the image.
    it 'moves every variant-pinned asset to its product before returning' do
      expect { subject.invoke }.not_to have_enqueued_job(Spree::Images::MigrateProductMediaJob)

      expect(master_image.reload.viewable).to eq(product_with_master_image)
      expect(variant_image.reload.viewable).to eq(product_with_variant_image)
    end

    it 'leaves products without variant-pinned assets alone' do
      performed = []
      allow_any_instance_of(Spree::Images::MigrateProductMediaJob).to receive(:perform).and_wrap_original do |original, product_id|
        performed << product_id
        original.call(product_id)
      end

      subject.invoke

      expect(performed).to contain_exactly(product_with_master_image.id, product_with_variant_image.id)
    end
  end

  context 'with a soft-deleted product' do
    let!(:product) { spree_products(:shirt) }
    let!(:image)   do
      Spree::Media.create!(
        attachment: attachable_fixture('thinking-cat.jpg'),
        viewable: Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      )
    end

    before { product.update_column(:deleted_at, Time.current) }

    it 'moves its variant-pinned images too' do
      subject.invoke

      expect(image.reload).to have_attributes(viewable_type: 'Spree::Product', viewable_id: product.id)
    end
  end

  context 'when one product fails to move' do
    let!(:broken)  { spree_products(:shirt) }
    let!(:healthy) { spree_products(:cap) }
    let!(:broken_image) do
      Spree::Media.create!(
        attachment: attachable_fixture('thinking-cat.jpg'),
        viewable: Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: broken)
      )
    end
    let!(:healthy_image) do
      Spree::Media.create!(
        attachment: attachable_fixture('thinking-cat.jpg'),
        viewable: Spree::Variant.create!(sku: 'SKU-4', prices: [{ currency: 'USD', amount: 19.99 }], product: healthy)
      )
    end

    before do
      allow_any_instance_of(Spree::Images::MigrateProductMediaJob).to receive(:perform).and_wrap_original do |original, product_id|
        raise ActiveRecord::Deadlocked, 'deadlock' if product_id == broken.id

        original.call(product_id)
      end
    end

    it 'reports the error with its backtrace' do
      allow(Rails.error).to receive(:report)

      expect { subject.invoke }.to raise_error(SystemExit).and output.to_stdout

      expect(Rails.error).to have_received(:report).with(an_instance_of(ActiveRecord::Deadlocked), source: 'spree.media',
                                                                                                   context: { product_id: broken.id })
    end

    it 'moves the others, names the product and stops the upgrade' do
      expect { subject.invoke }.to raise_error(SystemExit).and output(/product #{broken.id}: ActiveRecord::Deadlocked/).to_stdout

      expect(healthy_image.reload.viewable).to eq(healthy)
      expect(broken_image.reload.viewable_type).to eq('Spree::Variant')
    end
  end

  context 'when run twice' do
    let!(:product) { spree_products(:shirt) }
    let!(:variant) { Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
    let!(:asset)   { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

    it 'finds nothing left to move on the second run' do
      subject.invoke
      subject.reenable

      expect { subject.invoke }.to output(/of 0 products/).to_stdout
      expect(asset.reload.viewable).to eq(product)
    end
  end
end
