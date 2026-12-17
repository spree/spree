require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::ImportRowsController, type: :controller do
  render_views

  include_context 'API v3 Seller'

  let(:stock_import) { create(:stock_levels_import, store: store, seller: seller, user: seller_user) }

  before do
    create(:import_row, import: stock_import, data: { sku: 'SELLER-1' }.to_json)
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  # The rows carry the uploaded file back, so they need what the import
  # itself needs: a stock import's rows need `write_stock`.
  it "refuses a stock import's rows to a seller user who may not write stock" do
    get :index, params: { import_id: stock_import.prefixed_id }, as: :json

    expect(response).to have_http_status(:forbidden)
  end

  it 'lists them for a seller user who may write stock' do
    seller_role.update!(permissions: %w[write_products write_stock])

    get :index, params: { import_id: stock_import.prefixed_id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].size).to eq(1)
  end
end
