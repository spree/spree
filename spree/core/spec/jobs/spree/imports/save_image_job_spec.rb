require 'spec_helper'

RSpec.describe Spree::Imports::SaveImageJob do
  let(:product) { create(:product) }
  let(:url) { 'https://example.com/shirt.jpg' }

  it 'saves the image with the position and alt text from the file' do
    media = create(:image, viewable: product, external_url: url, position: 1)
    allow_any_instance_of(described_class).to receive(:image_already_saved?).and_return(true)

    described_class.perform_now(product.id, url, { position: 3, alt: 'Front of the shirt' })

    expect(media.reload).to have_attributes(position: 3, alt: 'Front of the shirt')
  end
end
