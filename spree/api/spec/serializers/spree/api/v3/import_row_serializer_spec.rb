# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::ImportRowSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:import_row) do
    Spree::ImportRow.create!(import: Spree::Imports::Products.create!(store: store, user: spree_admin_users(:admin)),
                             data: { 'slug' => 'test-product', 'name' => 'Test Product' }.to_json, row_number: 1)
  end
  let(:base_params) { { store: store, currency: 'USD' } }

  subject { described_class.new(import_row, params: base_params).to_h }

  it 'includes all expected attributes' do
    expect(subject.keys).to match_array(%w[
      id import_id row_number status validation_errors item_type item_id created_at updated_at
    ])
  end

  it 'returns the prefixed id' do
    expect(subject['id']).to eq(import_row.prefixed_id)
  end

  it 'returns prefixed import_id' do
    expect(subject['import_id']).to eq(import_row.import.prefixed_id)
  end
end
