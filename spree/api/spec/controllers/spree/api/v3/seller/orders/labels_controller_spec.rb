require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::Orders::LabelsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_user) do
    Spree.admin_user_class.create!(email: 'seller-staffer@example.com', password: 'secret123').tap { |user| seller.add_user(user) }
  end
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  let!(:order) { spree_orders(:ready_to_ship).tap { |order| order.update!(seller: seller) } }
  let(:fulfillment) { order.fulfillments.first }
  let(:signed_file) do
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf',
      service_name: Spree.private_storage_service_name
    ).signed_id
  end

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
    fulfillment.deliveries.destroy_all
  end

  it 'records a label the seller bought elsewhere' do
    post :create, params: {
      order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
      file_signed_id: signed_file, tracking_number: 'SELLER-LBL-1', cost: '4.20', currency: 'USD'
    }, as: :json

    expect(response).to have_http_status(:created)
    expect(json_response['source']).to eq('uploaded')
    expect(json_response['download_url']).to include('/seller/')
    expect(fulfillment.reload.tracking).to eq('SELLER-LBL-1')
  end

  # Buying and refunding need the operator's carrier account, so the seller
  # branch offers neither: a request with no file has nothing to record.
  it 'refuses a purchase request' do
    post :create, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json

    expect(response).to have_http_status(:unprocessable_content)
    expect(fulfillment.reload.shipping_labels).to be_empty
  end

  it 'exposes no refund action at all' do
    expect(described_class.action_methods).not_to include('refund')
    expect(Spree::Core::Engine.routes.routes.map { |route| route.path.spec.to_s }).
      not_to include(a_string_matching(%r{/seller/.*labels/.*refund}))
  end

  it 'streams the label back' do
    label = Spree::ShippingLabel.create!(
      owner: fulfillment, store: store, source: 'uploaded', status: 'purchased', file: signed_file
    )

    get :download, params: {
      order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
    }

    expect(response).to have_http_status(:ok)
    expect(response.body).to include('%PDF')
  end
end
