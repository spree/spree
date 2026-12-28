require 'spec_helper'

RSpec.describe Spree::ShippingDocument do
  # The rendered shape is the API contract, so it is pinned here rather than
  # left to whatever a serializer happens to do with the object.
  it 'renders as the kind and the url' do
    document = described_class.new(kind: 'commercial_invoice', url: 'https://carrier.example/ci.pdf')

    expect(document.as_json).to eq(kind: 'commercial_invoice', url: 'https://carrier.example/ci.pdf')
  end
end
