require 'spec_helper'

# Back-office lists draw dozens of 40–48px thumbnails per page, so the Admin
# and Seller APIs serve `thumbnail_url` as the `small` variant rather than the
# original upload (#15385). The Store API keeps the original.
RSpec.describe 'thumbnail_url sizes' do
  let(:store) { @default_store }
  let(:params) { { store: store, currency: 'USD' } }
  let(:product) { create(:product) }

  def attach_image(viewable)
    create(:media, viewable: viewable)
    viewable.reload
  end

  it 'serves the small variant for an admin line item and keeps the original for the storefront' do
    variant = create(:variant, product: product)
    attach_image(variant)
    variant.update_thumbnail!
    line_item = create(:line_item, variant: variant)

    admin_url = Spree::Api::V3::Admin::LineItemSerializer.new(line_item, params: params).to_h['thumbnail_url']
    store_url = Spree::Api::V3::LineItemSerializer.new(line_item, params: params).to_h['thumbnail_url']

    expect(admin_url).to include('/representations/')
    expect(store_url).to include('/blobs/')
  end

  it 'serves the small variant for a seller variant' do
    variant = create(:variant, product: product)
    attach_image(variant)

    url = Spree::Api::V3::Seller::VariantSerializer.new(variant, params: params).to_h['thumbnail_url']

    expect(url).to include('/representations/')
  end

  it 'serves the small variant for an admin variant' do
    variant = create(:variant, product: product)
    attach_image(variant)

    url = Spree::Api::V3::Admin::VariantSerializer.new(variant, params: params).to_h['thumbnail_url']

    expect(url).to include('/representations/')
  end

  it 'serves the small variant for a seller product' do
    attach_image(product)

    url = Spree::Api::V3::Seller::ProductSerializer.new(product, params: params).to_h['thumbnail_url']

    expect(url).to include('/representations/')
  end

  it "serves a video's poster, resized, instead of the video file" do
    video = build(:video_media, viewable: product)
    video.poster.attach(
      io: File.new(Spree::Core::Engine.root + 'spec/fixtures' + 'thinking-cat.jpg'),
      filename: 'poster.jpg'
    )
    video.save!
    product.reload

    url = Spree::Api::V3::Admin::ProductSerializer.new(product, params: params).to_h['thumbnail_url']

    expect(url).to include('/representations/')
    expect(url).not_to include('tiny-video')
  end

  it 'serves the small variant in reporting rows' do
    attach_image(product)

    expect(Spree::Reporting.image_url(product.primary_media)).to include('/representations/')
  end
end
