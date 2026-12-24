require 'spec_helper'

# Back-office lists draw dozens of 40–48px thumbnails per page, so the Admin
# and Seller APIs serve `thumbnail_url` as the `small` variant rather than the
# original upload (#15385). The Store API keeps the original.
RSpec.describe 'thumbnail_url sizes' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:params) { { store: store, currency: 'USD' } }
  let(:product) { spree_products(:shirt) }

  def attach_image(viewable)
    Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: viewable)
    viewable.reload
  end

  it 'serves the small variant for an admin line item and keeps the original for the storefront' do
    variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
    attach_image(variant)
    variant.update_thumbnail!
    line_item = Spree::LineItem.create!(order: spree_orders(:empty), quantity: 1, price: 10, variant: variant)

    admin_url = Spree::Api::V3::Admin::LineItemSerializer.new(line_item, params: params).to_h['thumbnail_url']
    store_url = Spree::Api::V3::LineItemSerializer.new(line_item, params: params).to_h['thumbnail_url']

    expect(admin_url).to include('/representations/')
    expect(store_url).to include('/blobs/')
  end

  it 'serves the small variant for a seller variant' do
    variant = Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
    attach_image(variant)

    url = Spree::Api::V3::Seller::VariantSerializer.new(variant, params: params).to_h['thumbnail_url']

    expect(url).to include('/representations/')
  end

  it 'serves the small variant for an admin variant' do
    variant = Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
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
    video = Spree::Media.new(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4'), viewable: product)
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
