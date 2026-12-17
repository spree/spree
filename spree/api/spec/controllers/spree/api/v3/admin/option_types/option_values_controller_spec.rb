require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::OptionTypes::OptionValuesController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:size) { create(:option_type, store: store, name: 'size', label: 'Size') }
  let!(:small) { create(:option_value, option_type: size, name: 'small', label: 'Small') }

  before { request.headers.merge!(headers) }

  it 'adds one value, keeping the rest of the list' do
    post :create, params: { option_type_id: size.prefixed_id, label: 'Extra large' }, as: :json

    expect(response).to have_http_status(:created)
    expect(json_response).to include('name' => 'extra-large', 'created_by_id' => admin_user.prefixed_id,
                                     'created_by_type' => 'admin_user')
    expect(size.option_values.reload.pluck(:name)).to eq(%w[small extra-large])
  end

  it 'answers an existing name with that value' do
    post :create, params: { option_type_id: size.prefixed_id, label: 'Small' }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['id']).to eq(small.prefixed_id)
  end

  it "is a 404 for another store's option type" do
    post :create, params: { option_type_id: create(:option_type, store: create(:store)).prefixed_id, label: 'Small' }, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
