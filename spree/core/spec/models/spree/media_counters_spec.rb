require 'spec_helper'

describe Spree::Media, type: :model do
  use_record_fixtures :catalog

  let(:media) { described_class.new }
  let(:image_file) { File.open("#{Spree::Core::Engine.root}/spec/fixtures/thinking-cat.jpg") }
  let(:text_file) { File.open("#{Spree::Core::Engine.root}/spec/fixtures/text-file.txt") }

  context 'validation' do
    it 'has attachment present' do
      media.attachment.attach(io: image_file, filename: 'thinking-cat.jpg')
      expect(media).to be_valid
    end

    it 'has attachment absent' do
      media.attachment.attach(nil)
      expect(media).not_to be_valid
    end

    it 'does not allow non-web image content types' do
      media.attachment.attach(io: text_file, filename: 'text-file.txt', content_type: 'text/plain')
      expect(media).not_to be_valid
    end
  end

  context 'cache expiration' do
    let!(:image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 1, viewable: viewable) }
    let!(:image_2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 2, viewable: viewable) }

    describe 'update position' do
      let(:product) { spree_products(:shirt) }
      let!(:variants) { Array.new(2) { Spree::Variant.create!(sku: "SKU-#{SecureRandom.hex(3)}", prices: [{ currency: 'USD', amount: 19.99 }], product: product) } }

      context 'when viewable is a product-level asset' do
        let(:viewable) { product }

        it 'touches product variants' do
          image.viewable.reload
          expect(image).to receive(:touch_product_variants)
          image.set_list_position(2)
        end
      end

      context 'when viewable is a variant' do
        let(:viewable) { variants.first }

        it 'does not touch product variants' do
          expect(image).not_to receive(:touch_product_variants)
          image.set_list_position(2)
        end
      end
    end
  end

  describe 'media_count counter cache' do
    let(:variant) { spree_variants(:large_mug) }

    it 'increments media_count when image is created' do
      expect {
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          viewable: variant
        )
      }.to change { variant.reload.media_count }.by(1)
    end

    it 'decrements media_count when image is destroyed' do
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
      expect { image.destroy }.to change { variant.reload.media_count }.by(-1)
    end
  end

  describe 'product media_count counter cache' do
    let(:product) { spree_products(:shirt) }
    let(:variant) { Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }

    it 'increments media_count when image is created on the default variant' do
      expect {
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          viewable: product.default_variant
        )
      }.to change { product.reload.media_count }.by(1)
    end

    it 'increments media_count when image is created on variant' do
      expect {
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          viewable: variant
        )
      }.to change { product.reload.media_count }.by(1)
    end

    it 'decrements media_count when image is destroyed' do
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
      expect { image.destroy }.to change { product.reload.media_count }.by(-1)
    end
  end

  describe 'thumbnail choice with video in the gallery' do
    let(:product) { spree_products(:shirt) }

    it 'skips a leading video that has no still' do
      video = Spree::Media.create!(
        media_type: 'video',
        attachment: attachable_fixture('tiny-video.mp4'),
        viewable: product,
        position: 1
      )
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product, position: 2)

      product.update_thumbnail!

      expect(product.reload.primary_media_id).to eq(image.id)
      expect(video.renderable_as_image?).to be(false)
    end

    it 'leaves no thumbnail when every row is a video without a still' do
      Spree::Media.create!(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4'), viewable: product, position: 1)

      product.update_thumbnail!

      # Better none than one that renders as a broken image.
      expect(product.reload.primary_media_id).to be_nil
    end

    it 'leaves a variant without a thumbnail on the same terms' do
      variant = Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      Spree::Media.create!(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4'), viewable: variant, position: 1)

      variant.update_thumbnail!

      expect(variant.reload.primary_media_id).to be_nil
    end

    it 'uses a leading video once it has a still' do
      video = Spree::Media.create!(
        media_type: 'external_video',
        external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        viewable: product,
        position: 1
      )
      Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product, position: 2)

      product.update_thumbnail!

      # A YouTube link carries the provider's own thumbnail, so it can lead.
      expect(product.reload.primary_media_id).to eq(video.id)
    end
  end

  describe 'media_count when a row changes owner' do
    let(:product) { spree_products(:shirt) }
    let(:other_product) { spree_products(:cap) }

    it 'clears the old owner thumbnail, which still pointed at the moved row' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      expect(product.reload.primary_media_id).to eq(media.id)

      media.update!(viewable: other_product)

      expect(product.reload.primary_media_id).to be_nil
      expect(other_product.reload.primary_media_id).to eq(media.id)
    end

    it 'treats a type-only change as a move' do
      variant = Spree::Variant.create!(sku: 'SKU-4', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)

      # Same numeric id on both sides, so only viewable_type changes. Watching
      # viewable_id alone would sit this move out and leave both owners wrong.
      Spree::Media.where(id: media.id).update_all(viewable_id: product.id)
      media.reload
      media.update!(viewable_type: 'Spree::Product')

      expect(media.send(:saved_change_to_viewable?)).to be(true)
      expect(media.reload.viewable).to eq(product)
    end

    it 'moves the count from the old owner to the new one' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      expect(product.reload.media_count).to eq(1)

      media.update!(viewable: other_product)

      expect(product.reload.media_count).to eq(0)
      expect(other_product.reload.media_count).to eq(1)
    end
  end

  describe 'primary_media_id updates' do
    let(:product) { spree_products(:shirt) }
    let(:variant) { product.default_variant }

    it 'sets variant primary_media_id when first image is created' do
      expect(variant.primary_media_id).to be_nil
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
      expect(variant.reload.primary_media_id).to eq(image.id)
    end

    it 'sets product primary_media_id when first image is created' do
      expect(product.primary_media_id).to be_nil
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
      expect(product.reload.primary_media_id).to eq(image.id)
    end

    it 'updates primary_media_id when first image is destroyed' do
      image1 = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant, position: 1)
      image2 = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant, position: 2)
      expect(variant.reload.primary_media_id).to eq(image1.id)

      image1.destroy
      expect(variant.reload.primary_media_id).to eq(image2.id)
    end

    it 'sets primary_media_id to nil when last image is destroyed' do
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
      expect(variant.reload.primary_media_id).to eq(image.id)

      image.destroy
      expect(variant.reload.primary_media_id).to be_nil
    end

    it 'updates primary_media_id when image position changes' do
      image1 = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant, position: 1)
      image2 = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant, position: 2)
      expect(variant.reload.primary_media_id).to eq(image1.id)

      image2.update!(position: 0)
      expect(variant.reload.primary_media_id).to eq(image2.id)
    end
  end
end
