require 'spec_helper'

RSpec.describe Spree::InvoiceRequest, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:placed) }

  it 'normalizes the tax number' do
    request = described_class.create!(store: order.store, order: order, tax_id: ' de 123.456-789 ')

    expect(request.tax_id).to eq('DE123456789')
  end

  it 'allows one open request per order' do
    described_class.create!(store: order.store, order: order)
    second = described_class.new(store: order.store, order: order)

    expect(second).not_to be_valid
    expect(second.errors.details[:base]).to include(error: :invoice_request_already_open)
  end

  it 'allows a new request once the earlier one is fulfilled' do
    described_class.create!(store: order.store, order: order, status: 'fulfilled')

    expect(described_class.new(store: order.store, order: order)).to be_valid
  end
end
