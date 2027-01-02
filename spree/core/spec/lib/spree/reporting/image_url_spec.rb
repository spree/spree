require 'spec_helper'

# Reporting rows mirror the Admin API's `thumbnail_url` (#15385).
RSpec.describe 'Spree::Reporting.image_url' do
  use_record_fixtures :catalog

  let(:product) { spree_products(:shirt) }

  it 'is nil without media' do
    expect(Spree::Reporting.image_url(nil)).to be_nil
  end

  it 'serves the small variant of an image' do
    media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)

    expect(Spree::Reporting.image_url(media)).to include('/representations/')
  end

  it "serves a video's poster, resized, instead of the video file" do
    video = Spree::Media.new(media_type: 'video', attachment: attachable_fixture('tiny-video.mp4'), viewable: product)
    video.poster.attach(
      io: File.new(Spree::Core::Engine.root + 'spec/fixtures' + 'thinking-cat.jpg'),
      filename: 'poster.jpg'
    )
    video.save!

    expect(Spree::Reporting.image_url(video)).to include('/representations/')
  end

  it 'falls back to the original when the size is not configured' do
    media = Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: product)

    expect(Spree::Reporting.image_url(media, variant_name: :missing)).to include('/blobs/')
  end
end
