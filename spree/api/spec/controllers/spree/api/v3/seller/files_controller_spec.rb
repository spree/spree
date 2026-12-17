require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::FilesController, type: :controller do
  render_views

  include_context 'API v3 Seller'

  let(:csv_params) do
    { filename: 'stock.csv', byte_size: 120, checksum: Digest::MD5.base64digest('stock'), content_type: 'text/csv' }
  end

  before do
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'POST #create' do
    # The file a stock import reads is uploaded here first.
    it 'takes a file from a seller user who may write stock and nothing else' do
      seller_role.update!(permissions: %w[write_stock])

      post :create, params: csv_params, as: :json

      expect(response).to have_http_status(:created)
    end

    it 'refuses a seller user who may only read' do
      seller_role.update!(permissions: %w[read_products])

      post :create, params: csv_params, as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end
end
