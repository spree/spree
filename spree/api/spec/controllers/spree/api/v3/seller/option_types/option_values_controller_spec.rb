require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::OptionTypes::OptionValuesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let!(:colour) { Spree::OptionType.create!(store: store, name: 'colour', label: 'Colour', kind: 'color_swatch') }
  let!(:red) { Spree::OptionValue.create!(option_type: colour, name: 'red', label: 'Red') }

  before do
    request.headers.merge!(seller_headers)
    allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return(level)
  end

  let(:level) { 'values' }

  def add_value(params = { label: 'Navy blue', color_code: '#000080' })
    post :create, params: params.merge(option_type_id: colour.prefixed_id), as: :json
  end

  it 'adds a value, recording the seller' do
    add_value

    expect(response).to have_http_status(:created)
    expect(json_response).to include('name' => 'navy-blue', 'label' => 'Navy blue', 'color_code' => '#000080')
    expect(json_response).not_to include('added_by_seller_id')
    expect(colour.option_values.find_by!(name: 'navy-blue').added_by_seller).to eq(seller)
  end

  it 'answers an existing name with that value, unchanged' do
    add_value(label: 'RED', color_code: '#000000')

    expect(response).to have_http_status(:ok)
    expect(json_response['id']).to eq(red.prefixed_id)
    expect(red.reload.slice(:label, :color_code)).to eq('label' => 'Red', 'color_code' => nil)
  end

  it 'refuses a malformed colour' do
    add_value(label: 'Navy', color_code: 'navy')

    expect(response).to have_http_status(:unprocessable_content)
  end

  it "is a 404 for another store's option type" do
    elsewhere = Spree::OptionType.create!(name: 'option-type-2', label: 'Option Type 2', store: spree_stores(:other))

    post :create, params: { option_type_id: elsewhere.prefixed_id, label: 'Navy' }, as: :json

    expect(response).to have_http_status(:not_found)
  end

  context 'while the marketplace manages its options' do
    let(:level) { 'none' }

    it 'refuses with a 422 naming the rule' do
      expect { add_value }.not_to change(Spree::OptionValue, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq('The marketplace manages its option values, so sellers cannot add one.')
    end
  end

  context 'without write_products' do
    let(:seller_role) { Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_products]) }

    it 'is forbidden' do
      add_value

      expect(response).to have_http_status(:forbidden)
    end
  end
end
