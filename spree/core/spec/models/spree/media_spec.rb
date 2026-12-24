require 'spec_helper'

describe Spree::Media, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::Media.new(viewable: spree_products(:shirt), attachment: attachable_fixture('thinking-cat.jpg')) }

  it_behaves_like 'metadata'
  it_behaves_like 'lifecycle events', event_prefix: 'media'

  describe 'named variants' do
    let(:reflection) { described_class.attachment_reflections['attachment'] }

    it 'defines preprocessed variants based on config' do
      expected_variants = Spree::Config.product_image_variant_sizes.keys + [:embed]
      expect(reflection.named_variants.keys).to match_array(expected_variants)
    end

    describe ':embed' do
      let(:named_variant) { reflection.named_variants[:embed] }

      # The gallery sizes crop to a square; an image inside a description keeps
      # whatever shape the merchant gave it.
      it 'bounds the image without cropping it' do
        expect(named_variant.transformations[:resize_to_limit]).to eq(Spree::Config.rich_text_image_size)
        expect(named_variant.transformations).not_to have_key(:resize_to_fill)
      end

      # Most files are never embedded in a description, so this one is built on
      # first use rather than on every upload.
      it 'is not preprocessed' do
        expect(named_variant.instance_variable_get(:@preprocessed)).to be_falsey
      end
    end

    Spree::Config.product_image_variant_sizes.each do |name, (width, height)|
      it "defines :#{name} variant with correct options" do
        named_variant = reflection.named_variants[name]
        expect(named_variant).to be_present
        expect(named_variant.transformations[:resize_to_fill]).to eq([width, height])
        expect(named_variant.transformations[:format]).to eq('webp')
        expect(named_variant.instance_variable_get(:@preprocessed)).to eq(true)
      end
    end
  end

  describe 'store' do
    it 'follows the product it is placed on' do
      product = spree_products(:shirt)
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)

      expect(media.store).to eq(product.store)
    end

    it 'follows the variant product for a variant-pinned row' do
      variant = spree_variants(:large_mug)
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)

      expect(media.store).to eq(variant.product.store)
    end

    # A library upload has no viewable to follow, so it belongs to the store
    # whose dashboard uploaded it.
    it 'falls back to the current store when unplaced' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: nil)

      expect(media.viewable).to be_nil
      expect(media.store).to eq(Spree::Store.default)
    end

    it 'is required' do
      media = Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'), viewable: nil)
      media.store = nil
      allow(Spree::Current).to receive(:store).and_return(nil)

      expect(media).not_to be_valid
      expect(media.errors[:store]).to be_present
    end
  end

  describe 'viewable types' do
    def media_on(type)
      Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'), viewable: nil).tap do |media|
        media.viewable_type = type
        media.viewable_id = 1
      end
    end

    # The polymorphic column would otherwise accept any constant name, and an
    # unknown one raises on load rather than reaching this validation.
    it 'rejects a type that is not registered' do
      media = media_on('Nope::Model')

      expect(media).not_to be_valid
      expect(media.errors[:viewable_type]).to be_present
    end

    it 'accepts a type an extension registered' do
      original = Spree.media_viewable_types
      Spree.media_viewable_types += ['MyApp::Lookbook']

      media = media_on('MyApp::Lookbook')
      media.valid?

      expect(media.errors[:viewable_type]).to be_empty
    ensure
      Spree.media_viewable_types = original
    end
  end

  describe 'a row that predates the store column' do
    # Between db:migrate and spree:upgrade:backfill_media_store_ids every
    # existing row carries nil. Editing one must not fail validation.
    it 'adopts a store on its next save' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: spree_products(:shirt))
      described_class.unscoped.where(id: media.id).update_all(store_id: nil)

      legacy = described_class.find(media.id)
      legacy.alt = 'Edited'

      expect(legacy.save).to be(true)
      expect(legacy.reload.store_id).to be_present
    end

    it 'still refuses moving a row between stores' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: spree_products(:shirt))
      media.store = spree_stores(:other)

      expect(media.save).to be(false)
      expect(media.errors[:store]).to be_present
    end
  end

  describe 'library scopes' do
    let!(:placed) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: spree_products(:shirt)) }
    let!(:unplaced) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: nil) }

    it 'separates placed rows from library uploads' do
      expect(described_class.attached).to include(placed)
      expect(described_class.attached).not_to include(unplaced)
      expect(described_class.unattached).to include(unplaced)
      expect(described_class.unattached).not_to include(placed)
    end
  end

  describe '.distinct_by_file' do
    let(:source) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: spree_products(:shirt)) }

    it 'keeps one row per shared file' do
      copy = source.duplicate_for(spree_products(:cap))
      copy.save!

      result = described_class.distinct_by_file.where(id: [source.id, copy.id])

      expect(result).to contain_exactly(copy)
    end

    it 'keeps rows whose files differ' do
      other = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: spree_products(:cap))

      result = described_class.distinct_by_file.where(id: [source.id, other.id])

      expect(result).to contain_exactly(source, other)
    end

    # Grouping globally let another tenant's row win, which hid the file from
    # the library that owns it entirely.
    it 'keeps a file visible in its own store when another store shares it' do
      other_store = spree_stores(:other)
      source.duplicate_for(Spree::Product.create!(
                             name: 'Product 1',
                             sku: 'PRODUCT-1',
                             status: 'active',
                             prices: [{ currency: 'USD', amount: 19.99 }],
                             store: other_store
                           )).save!

      expect(source.store.media.distinct_by_file).to include(source)
    end

    # An external video has no attachment to group by, so it can't be folded
    # into another row's file.
    it 'keeps external videos' do
      video = Spree::Media.create!(
        media_type: 'external_video',
        external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        viewable: spree_products(:cap)
      )

      expect(described_class.distinct_by_file).to include(video)
    end
  end

  describe '#duplicate_for' do
    let(:source) do
      Spree::Media.create!(
        attachment: attachable_fixture('thinking-cat.jpg'),
        viewable: spree_products(:shirt),
        alt: 'Front view'
      )
    end
    let(:target) { spree_products(:cap) }

    # The whole point of the design: placing a file elsewhere costs a row, not
    # a second copy of the file.
    it 'shares the blob rather than uploading a second copy' do
      copy = source.duplicate_for(target)

      expect { copy.save! }.not_to change(ActiveStorage::Blob, :count)
      expect(copy.attachment.blob).to eq(source.attachment.blob)
    end

    it 'copies the descriptive attributes' do
      source.update!(focal_point_x: 0.25, focal_point_y: 0.75)
      copy = source.duplicate_for(target)

      expect(copy.alt).to eq('Front view')
      expect(copy.media_type).to eq(source.media_type)
      expect(copy.focal_point).to eq({ x: 0.25, y: 0.75 })
    end

    it 'belongs to the new owner, leaving the source in place' do
      copy = source.duplicate_for(target)
      copy.save!

      expect(copy.viewable).to eq(target)
      expect(source.reload.viewable).not_to eq(target)
    end

    # Media follows the thing it is a picture of, so a copy takes the target's
    # store rather than inheriting the one the source came from.
    it 'belongs to the target product store' do
      other_store = spree_stores(:other)
      target = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      )

      copy = source.duplicate_for(target)
      copy.save!

      expect(copy.store).to eq(other_store)
    end

    it 'takes no variant links from the source' do
      product = source.product
      variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      source.update!(variant_ids: [variant.id])

      copy = source.duplicate_for(target)
      copy.save!

      expect(copy.variants).to be_empty
    end

    # Deleting one placement must not pull the file out from under the others.
    it 'leaves the file intact when one copy is destroyed' do
      copy = source.duplicate_for(target)
      copy.save!
      blob = source.attachment.blob

      perform_enqueued_jobs { copy.destroy! }

      expect(ActiveStorage::Blob.exists?(blob.id)).to be(true)
      expect(source.reload.attachment).to be_attached
    end

    context 'with a video and its poster' do
      let(:source) do
        Spree::Media.create!(
          media_type: 'video',
          attachment: attachable_fixture('tiny-video.mp4'),
          viewable: spree_products(:belt)
        )
      end

      it 'shares the poster blob too' do
        source.poster.attach(
          io: File.new(Spree::Core::Engine.root + 'spec/fixtures' + 'thinking-cat.jpg'),
          filename: 'thinking-cat.jpg'
        )
        source.save!

        copy = source.duplicate_for(target)
        copy.save!

        expect(copy.poster.blob).to eq(source.poster.blob)
      end
    end
  end

  describe '#product' do
    it 'returns the product when viewable is a Variant' do
      variant = spree_variants(:large_mug)
      asset = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant)
      expect(asset.product).to eq(variant.product)
    end

    it 'returns the product when viewable is a Product' do
      product = spree_products(:shirt)
      asset = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      expect(asset.product).to eq(product)
    end
  end

  describe '#focal_point' do
    let(:asset) { Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'), focal_point_x: 0.5, focal_point_y: 0.3) }

    it 'returns hash with x and y' do
      expect(asset.focal_point).to eq({ x: 0.5, y: 0.3 })
    end

    it 'returns nil when coordinates are not set' do
      asset.focal_point_x = nil
      expect(asset.focal_point).to be_nil
    end
  end

  describe '#focal_point=' do
    let(:asset) { Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg')) }

    it 'sets x and y from hash' do
      asset.focal_point = { x: 0.25, y: 0.75 }
      expect(asset.focal_point_x).to eq(0.25)
      expect(asset.focal_point_y).to eq(0.75)
    end

    it 'clears focal point when set to nil' do
      asset.focal_point = { x: 0.5, y: 0.5 }
      asset.focal_point = nil
      expect(asset.focal_point_x).to be_nil
      expect(asset.focal_point_y).to be_nil
    end
  end

  describe 'media_type' do
    it 'accepts valid media types' do
      %w[image video external_video].each do |type|
        asset = Spree::Media.new(media_type: type)
        asset.valid?
        expect(asset.errors[:media_type]).to be_empty
      end
    end

    it 'rejects invalid media types' do
      asset = Spree::Media.new(media_type: 'audio')
      expect(asset).not_to be_valid
      expect(asset.errors[:media_type]).to be_present
    end

    it 'defaults to image' do
      asset = Spree::Media.new
      expect(asset.media_type).to eq('image')
    end

    it 'answers a predicate per media type' do
      expect(Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'))).to be_image
      expect(Spree::Media.new(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4'))).to be_video
      expect(Spree::Media.new(
               media_type: 'external_video',
               external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'
             )).to be_external_video
    end
  end

  # An image is resized into its preprocessed variants right after upload, so
  # bytes that only claim to be an image must be refused before they are
  # stored, not fail later in every variant job.
  describe 'image bytes' do
    let(:fake_webp) { "RIFX\x00\x00\x00\x00 definitely not an image" }

    def attach_bytes(media, bytes, filename:, content_type:)
      media.attachment.attach(io: StringIO.new(bytes.b), filename: filename, content_type: content_type)
    end

    it 'refuses a file named and declared as webp whose bytes are not an image' do
      media = Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'))
      attach_bytes(media, fake_webp, filename: 'photo.webp', content_type: 'image/webp')

      expect(media).not_to be_valid
      expect(media.errors[:attachment]).to include('is not a file type we accept')
    end

    it 'refuses an image uploaded directly whose stored bytes are not an image' do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(fake_webp.b), filename: 'photo.webp',
                                                    content_type: 'image/webp', identify: false)
      media = Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'))
      media.attachment.attach(blob.signed_id)

      expect(media).not_to be_valid
      expect(media.errors[:attachment]).to include('is not a file type we accept')
    end

    it 'accepts a real image' do
      media = Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'))
      media.attachment.attach(
        io: File.open(Spree::Core::Engine.root.join('spec/fixtures/files/icon_256x256.png')),
        filename: 'renamed.png'
      )

      expect(media).to be_valid
    end

    # The bytes were checked when the file arrived; saving the row again must
    # not read them back from storage.
    it 'does not read an unchanged attachment again on save' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
      service = ActiveStorage::Blob.services.fetch(media.attachment.blob.service_name)
      expect(service).not_to receive(:download_chunk)

      media.update!(alt: 'A cat, thinking')
    end

    it 'refuses a poster whose bytes are not an image' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')
      asset.poster.attach(io: StringIO.new(fake_webp.b), filename: 'poster.webp', content_type: 'image/webp')

      expect(asset).not_to be_valid
      expect(asset.errors[:poster]).to include('is not a file type we accept')
    end

    # A poster sent as a signed id is attached only after save, where a refusal
    # would be swallowed and the poster would silently never appear.
    it 'refuses a poster signed id whose bytes are not an image' do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(fake_webp.b), filename: 'poster.webp',
                                                    content_type: 'image/webp', identify: false)
      asset = Spree::Media.create!(
        media_type: 'external_video',
        external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'
      )
      asset.poster_signed_id = blob.signed_id

      expect(asset.save).to be(false)
      expect(asset.errors[:poster]).to include('is not a file type we accept')
      expect(asset.reload.poster).not_to be_attached
    end

    # A zip archive is a real file type, so the bytes identify it outright —
    # an image name must not talk it into being an image.
    it 'refuses an archive named as an image' do
      name = 'payload.txt'
      body = 'hello'
      crc = Zlib.crc32(body)
      local = [0x04034b50, 20, 0, 0, 0, 0, crc, body.bytesize, body.bytesize, name.bytesize, 0].pack('Vv5V3v2')
      local += name + body
      central = [0x02014b50, 20, 20, 0, 0, 0, 0, crc, body.bytesize, body.bytesize,
                 name.bytesize, 0, 0, 0, 0, 0, 0].pack('Vv6V3v5V2')
      central += name
      ending = [0x06054b50, 0, 0, 1, 1, central.bytesize, local.bytesize, 0].pack('Vv4V2v')

      media = Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'))
      attach_bytes(media, local + central + ending, filename: 'photo.png', content_type: 'image/png')

      expect(media).not_to be_valid
      expect(media.errors[:attachment]).to include('is not a file type we accept')
    end

    # A file kept as a video was never checked as an image, and turning the row
    # into one starts the image variant jobs on it.
    it 'refuses turning a row into an image when its file is not one' do
      media = Spree::Media.create!(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4'))
      media.attachment.blob.update_columns(content_type: 'image/webp', filename: 'photo.webp')
      media.reload

      expect(media.update(media_type: 'image')).to be(false)
      expect(media.errors[:attachment]).to include('is not a file type we accept')
    end

    it 'accepts turning a row into an image when its file is one' do
      media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
      media.update_column(:media_type, 'video')
      media.reload

      media.media_type = 'image'

      expect(media).to be_valid
    end
  end

  describe 'video' do
    it 'requires a file, not a URL' do
      asset = Spree::Media.new(media_type: 'video')

      expect(asset).not_to be_valid
      expect(asset.errors[:attachment]).to be_present
    end

    it 'rejects a file type browsers cannot play' do
      asset = Spree::Media.new(media_type: 'video')
      asset.attachment.attach(
        io: File.new(Spree::Core::Engine.root + 'spec/fixtures' + 'text-file.txt'),
        filename: 'text-file.txt',
        content_type: 'text/plain'
      )

      expect(asset).not_to be_valid
      expect(asset.errors[:attachment]).to be_present
    end

    it 'reports as playable' do
      expect(Spree::Media.new(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4')).playable_video?).to be(true)
      expect(Spree::Media.new(
        media_type: 'external_video',
        external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'
      ).playable_video?).to be(true)
      expect(Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg')).playable_video?).to be(false)
    end
  end

  describe 'external video' do
    it 'accepts a Vimeo link' do
      expect(Spree::Media.new(media_type: 'external_video', external_video_url: 'https://vimeo.com/123456789')).to be_valid
    end

    it 'requires a URL' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: nil)

      expect(asset).not_to be_valid
      expect(asset.errors[:external_video_url]).to be_present
    end

    it 'rejects a link Spree cannot embed' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://example.com/clip.mp4')

      expect(asset).not_to be_valid
      expect(asset.errors[:external_video_url]).to include('must be a YouTube or Vimeo link')
    end

    it 'needs no attachment' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')

      expect(asset.attachment).not_to be_attached
      expect(asset).to be_valid
    end

    it 'exposes the parsed video' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')

      expect(asset.external_video.provider).to eq('youtube')
      expect(asset.external_video.embed_url).to eq('https://www.youtube.com/embed/dQw4w9WgXcQ')
    end

    it 'strips whitespace around the URL' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: '  https://vimeo.com/123456789  ')

      expect(asset.external_video_url).to eq('https://vimeo.com/123456789')
    end

    it 're-parses after the URL changes' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')
      expect(asset.external_video.provider).to eq('youtube')

      asset.external_video_url = 'https://vimeo.com/123456789'
      expect(asset.external_video.provider).to eq('vimeo')
    end

    it 'attaches a poster only once the record saves' do
      poster = ActiveStorage::Blob.create_and_upload!(
        io: File.open(Spree::Core::Engine.root + 'spec/fixtures' + 'thinking-cat.jpg'),
        filename: 'poster.jpg', content_type: 'image/jpeg'
      )
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://example.com/nope')
      asset.poster_signed_id = poster.signed_id

      # The record is invalid, so nothing should reach storage.
      expect(asset.save).to be(false)
      expect(asset.poster).not_to be_attached
    end

    it 'removes the poster when the signed id is blank' do
      poster = ActiveStorage::Blob.create_and_upload!(
        io: File.open(Spree::Core::Engine.root + 'spec/fixtures' + 'thinking-cat.jpg'),
        filename: 'poster.jpg', content_type: 'image/jpeg'
      )
      asset = Spree::Media.create!(
        media_type: 'external_video',
        external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ'
      )
      asset.update!(poster_signed_id: poster.signed_id)
      expect(asset.reload.poster).to be_attached

      asset.update!(poster_signed_id: '')

      expect(asset.reload.poster).not_to be_attached
    end

    it 'rejects a signed id it cannot resolve' do
      asset = Spree::Media.new(
        media_type: 'external_video',
        external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        poster_signed_id: 'not-a-real-signed-id'
      )

      # A tampered id raises inside attach, which would be a 500 after the row
      # was already written — it has to fail as a validation instead.
      expect(asset).not_to be_valid
      expect(asset.errors[:poster]).to be_present
    end

    it 'rejects a poster that is not a web image' do
      asset = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')
      asset.poster.attach(
        io: File.open(Spree::Core::Engine.root + 'spec/fixtures' + 'text-file.txt'),
        filename: 'notes.txt', content_type: 'text/plain'
      )

      expect(asset).not_to be_valid
      expect(asset.errors[:poster]).to be_present
    end

    it 'falls back to the provider thumbnail when no poster was uploaded' do
      video = Spree::Media.new(media_type: 'external_video', external_video_url: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ')

      expect(video.still_image).to be_nil
      expect(video.provider_still_url).to eq('https://img.youtube.com/vi/dQw4w9WgXcQ/hqdefault.jpg')
    end
  end

  describe 'counter caches with product viewable' do
    let(:product) { spree_products(:shirt) }

    it 'increments media_count on product when image is created' do
      expect { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product) }.
        to change { product.reload.media_count }.by(1)
    end

    it 'decrements media_count on product when image is destroyed' do
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      expect { image.destroy }.to change { product.reload.media_count }.by(-1)
    end
  end

  describe 'thumbnail updates with product viewable' do
    let(:product) { spree_products(:shirt) }

    it 'sets product primary_media_id when image is created' do
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      expect(product.reload.primary_media_id).to eq(image.id)
    end

    it 'clears product primary_media_id when image is destroyed' do
      image = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)
      image.destroy
      expect(product.reload.primary_media_id).to be_nil
    end
  end

  # New-product uploads in the admin save assets with viewable_type set but
  # viewable_id still blank — the product doesn't exist yet. Callbacks must
  # not dereference the missing viewable.
  describe 'orphan asset (viewable_type set, viewable_id nil)' do
    it 'creates and destroys without raising' do
      asset = nil
      expect {
        asset = Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          viewable_type: 'Spree::Product',
          viewable_id: nil
        )
      }.not_to raise_error
      expect(asset.viewable).to be_nil
      expect { asset.destroy! }.not_to raise_error
    end
  end

  describe '.with_session_uploaded_assets_uuid' do
    subject { described_class.with_session_uploaded_assets_uuid(uuid) }

    let!(:assets) { Array.new(2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), session_id: uuid) } }
    let!(:other_assets) { Array.new(2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), session_id: SecureRandom.uuid) } }

    let(:uuid) { SecureRandom.uuid }

    it 'returns assets with the given uuid' do
      expect(subject).to match_array(assets)
    end
  end

  context 'external URL' do
    before do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'external',
        key: 'url',
        resource_type: 'Spree::Media'
      )
    end

    describe '.with_external_url' do
      it 'returns assets with the given external URL' do
        asset = Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          external_url: 'https://example.com/Example-Image-001.png'
        )
        expect(described_class.with_external_url('https://example.com/Example-Image-001.png')).to include(asset)
      end

      it 'returns no assets if the external URL is blank' do
        expect(described_class.with_external_url(nil)).to be_empty
      end

      # A store that has not run the 6.1 upgrade step yet.
      it 'still finds an asset whose URL is in the pre-6.1 custom field' do
        asset = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
        asset.set_custom_field('external.url', 'https://example.com/Example-Image-001.png')

        expect(described_class.with_external_url('https://example.com/Example-Image-001.png')).to include(asset)
      end
    end

    describe '#external_url' do
      it 'returns the external URL' do
        asset = Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          external_url: 'https://example.com/Example-Image-001.png'
        )

        expect(asset.reload.external_url).to eq('https://example.com/Example-Image-001.png')
        expect(asset.custom_fields).to be_empty
      end

      it 'returns nil if the external URL is blank' do
        asset = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
        expect(asset.external_url).to be_nil
      end

      it 'falls back to the pre-6.1 custom field, with a deprecation warning' do
        asset = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
        asset.set_custom_field('external.url', 'https://example.com/Example-Image-001.png')

        expect(Spree::Deprecation).to receive(:warn).with(/external.url custom field is deprecated.*Spree 6.4/)
        expect(asset.external_url).to eq('https://example.com/Example-Image-001.png')
      end

      # store_id is filled in at before_validation, so a row still being built
      # has none.
      it 'files a custom field definition on the viewable store while the row is unsaved' do
        other_store = spree_stores(:other)
        product = Spree::Product.create!(
          name: 'Product 3',
          sku: 'PRODUCT-3',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: other_store
        )
        Spree::Current.store = nil

        media = product.images.new(viewable: product)

        expect(media.send(:custom_field_definition_store)).to eq(other_store)
      end
    end

    describe '#external_url=' do
      it 'sets the external URL' do
        asset = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'))
        asset.external_url = 'https://example.com/Example-Image-001.png'
        expect(asset.external_url).to eq('https://example.com/Example-Image-001.png')
      end

      it 'sets the external URL on an unsaved media, which the job does before saving it' do
        asset = Spree::Media.new(attachment: attachable_fixture('thinking-cat.jpg'))
        asset.external_url = 'https://example.com/Example-Image-001.png'
        asset.save!

        expect(asset.reload.external_url).to eq('https://example.com/Example-Image-001.png')
      end

      # `has_many_inversing` is an app-level setting, so rely on the association itself rather
      # than on it: a custom field built on an unsaved owner must know that owner.
      it 'declares the inverse of custom_fields explicitly' do
        reflection = described_class.reflect_on_association(:custom_fields)

        expect(reflection.options[:inverse_of]).to eq(:resource)
      end
    end
  end
end
