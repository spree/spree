# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::StockTransferSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:stock_transfer) do
    Spree::StockTransfer.create!(
      store: store, source_location: spree_stock_locations(:warehouse), destination_location: spree_stock_locations(:shop),
      reference: 'Restocking the Brooklyn shop', items: [Spree::StockTransferItem.new(variant: spree_variants(:shirt), quantity_shipped: 5)]
    )
  end
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(stock_transfer, params: base_params).to_h }

  # No `type`: Spree::StockTransfer has no STI subclasses, so the column is a
  # legacy vestige that is always nil.
  it 'includes all expected attributes' do
    expect(subject.keys).to match_array(%w[
      id number reference source_location_id destination_location_id created_at updated_at
    ])
  end

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(stock_transfer.prefixed_id)
  end

  it 'returns prefixed source_location_id' do
    expect(subject['source_location_id']).to eq(stock_transfer.source_location.prefixed_id)
  end

  it 'returns prefixed destination_location_id' do
    expect(subject['destination_location_id']).to eq(stock_transfer.destination_location.prefixed_id)
  end
end
