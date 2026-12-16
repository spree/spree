require 'spec_helper'

# Reporting rows mirror the Admin API's `thumbnail_url` (#15385).
RSpec.describe 'Spree::Reporting.image_url' do
  let(:product) { create(:product) }

  it 'is nil without media' do
    expect(Spree::Reporting.image_url(nil)).to be_nil
  end

  it 'serves the small variant of an image' do
    media = create(:media, viewable: product)

    expect(Spree::Reporting.image_url(media)).to include('/representations/')
  end

  it "serves a video's poster, resized, instead of the video file" do
    video = build(:video_media, viewable: product)
    video.poster.attach(
      io: File.new(Spree::Core::Engine.root + 'spec/fixtures' + 'thinking-cat.jpg'),
      filename: 'poster.jpg'
    )
    video.save!

    expect(Spree::Reporting.image_url(video)).to include('/representations/')
  end

  it 'falls back to the original when the size is not configured' do
    media = create(:media, viewable: product)

    expect(Spree::Reporting.image_url(media, variant_name: :missing)).to include('/blobs/')
  end
end
