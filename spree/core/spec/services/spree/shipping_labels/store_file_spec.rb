require 'spec_helper'
require 'ssrf_filter'

RSpec.describe Spree::ShippingLabels::StoreFile do
  use_record_fixtures

  subject(:service) { described_class.new }

  let(:store) { @default_store }
  let(:fulfillment) { spree_orders(:ready_to_ship).fulfillments.first }
  let(:label) do
    Spree::ShippingLabel.create!(
      source: 'purchased',
      status: 'purchased',
      carrier: 'ups',
      service: 'Ground',
      tracking_number: '1Z879E93034681',
      external_id: 'shp_1',
      cost: 7.25,
      currency: 'USD',
      format: 'pdf',
      owner: fulfillment,
      metadata: { 'file_url' => 'https://carrier.example/label.pdf' }
    )
  end

  def http_response(code, body)
    Net::HTTPResponse::CODE_TO_OBJ[code].new('1.1', code, 'x').tap do |response|
      allow(response).to receive(:body).and_return(body)
    end
  end

  it 'fetches the provider copy into private storage' do
    allow(SsrfFilter).to receive(:get).with('https://carrier.example/label.pdf', anything).
      and_return(http_response('200', "%PDF-1.4\n%label\n"))

    result = service.call(shipping_label: label)

    expect(result).to be_success
    expect(label.reload.file).to be_attached
    expect(label.file.filename.to_s).to end_with('.pdf')
    expect(label).not_to be_file_pending
  end

  it 'fails without touching the label when the carrier answers an error' do
    allow(SsrfFilter).to receive(:get).and_return(http_response('404', ''))

    result = service.call(shipping_label: label)

    expect(result).to be_failure
    expect(result.error.to_s).to include('404')
    expect(label.reload.file).not_to be_attached
  end

  it 'refuses a file whose bytes are not a label' do
    allow(SsrfFilter).to receive(:get).and_return(http_response('200', '<html>nope</html>'))

    expect(service.call(shipping_label: label)).to be_failure
    expect(label.reload.file).not_to be_attached
  end

  it 'is a no-op once the file is stored' do
    stored = label
    stored.file.attach(io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf')
    expect(SsrfFilter).not_to receive(:get)

    expect(service.call(shipping_label: stored)).to be_success
  end
  # The purchase behind the file is already a fact, so a carrier CDN that is
  # down is a failed fetch carrying its own reason, never a raised exception.
  it 'reports the reason when the carrier cannot be reached' do
    allow(SsrfFilter).to receive(:get).and_raise(SocketError.new('getaddrinfo failed'))

    result = service.call(shipping_label: label)

    expect(result).to be_failure
    expect(result.error.to_s).to include('getaddrinfo failed')
    expect(label.reload.file).not_to be_attached
  end

  it 'reports a blocked address the same way' do
    allow(SsrfFilter).to receive(:get).and_raise(SsrfFilter::PrivateIPAddress.new('private'))

    expect(service.call(shipping_label: label)).to be_failure
  end
end
