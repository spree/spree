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

  it 'sets the small size on every back-office serializer that renders thumbnail_url' do
    serializers = [
      Spree::Api::V3::Admin::ProductSerializer,
      Spree::Api::V3::Admin::VariantSerializer,
      Spree::Api::V3::Admin::LineItemSerializer,
      Spree::Api::V3::Admin::StockLevelSerializer,
      Spree::Api::V3::Admin::MembershipProductSerializer,
      Spree::Api::V3::Admin::PurchaseOrderItemSerializer,
      Spree::Api::V3::Admin::StockReceiptItemSerializer,
      Spree::Api::V3::Admin::StockTransferItemSerializer,
      Spree::Api::V3::Seller::ProductSerializer,
      Spree::Api::V3::Seller::VariantSerializer,
      Spree::Api::V3::Seller::OrderLineItemSerializer
    ]

    expect(serializers.map { |klass| klass.allocate.send(:thumbnail_variant) }).to all(eq(:small))
    expect(Spree::Api::V3::ProductSerializer.allocate.send(:thumbnail_variant)).to be_nil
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
