require 'spec_helper'
require 'ssrf_filter'
require 'spree/testing_support/label_provider'
require 'ssrf_filter'

RSpec.describe Spree::Api::V3::Admin::Orders::LabelsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:fulfillment) { order.fulfillments.first }
  let(:signed_file) do
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf',
      service_name: Spree.private_storage_service_name
    ).signed_id
  end

  before do
    request.headers.merge!(headers)
    Spree::TestingSupport::LabelProvider.reset!
    allow(SsrfFilter).to receive(:get).and_raise(SocketError.new('offline'))
  end

  def label_with_delivery(source:)
    Spree::ShippingLabel.create!(
      owner: fulfillment, store: store, source: source, status: 'purchased', carrier: 'ups',
      external_id: ('shp_1' if source == 'purchased'), cost: 7.25, currency: 'USD'
    ).tap do |label|
      Spree::Delivery.create!(owner: fulfillment, store: store, shipping_label: label, tracking_number: '1Z879E930346834440')
      fulfillment.deliveries.reset
    end
  end

  describe 'POST #create' do
    context 'buying through the provider' do
      before do
        allow_any_instance_of(Spree::Fulfillment).to receive(:provider).and_return(Spree::TestingSupport::LabelProvider.new)
        fulfillment.deliveries.destroy_all
      end

      it 'buys the label and answers with it' do
        post :create, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('lbl_')
        expect(json_response['source']).to eq('purchased')
        expect(json_response['status']).to eq('purchased')
        expect(json_response['cost']).to eq('7.25')
        expect(json_response['owner_type']).to eq('fulfillment')
        expect(json_response['download_url']).to include('/labels/')
        expect(fulfillment.reload.tracking).to eq('1Z879E930346834440')
      end

      it 'refuses a second label while one is active' do
        post :create, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json
        post :create, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'recording an uploaded label' do
      before { fulfillment.deliveries.destroy_all }

      it 'records the file, the cost and the consignment' do
        post :create, params: {
          order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id,
          file_signed_id: signed_file, tracking_number: '1Z879E930346834440', cost: '6.50', currency: 'USD'
        }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['source']).to eq('uploaded')
        expect(json_response['cost']).to eq('6.50')
        expect(fulfillment.reload.tracking).to eq('1Z879E930346834440')
      end

      it 'refuses a file sent under its old name rather than buying a label' do
        expect(Spree.shipping_label_purchase_workflow).not_to receive(:call)

        post :create, params: {
          order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, file: signed_file, tracking_number: 'X'
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('parameter_invalid')
      end

      it 'refuses an upload with no tracking number' do
        post :create, params: {
          order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, file_signed_id: signed_file
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'GET #download' do
    it 'streams the stored file rather than redirecting to storage' do
      label = Spree::ShippingLabel.create!(
        owner: fulfillment, store: store, source: 'purchased', status: 'purchased', file: signed_file
      )

      get :download, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Disposition']).to include('attachment')
      expect(response.body).to include('%PDF')
    end

    it 'proxies the carrier copy while the fetch is pending' do
      label = Spree::ShippingLabel.create!(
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
        metadata: { 'file_url' => 'https://carrier.example/l.pdf' }
      )

      get :download, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }

      expect(response).to redirect_to('https://carrier.example/l.pdf')
    end
  end

  describe 'PATCH #refund' do
    before do
      allow_any_instance_of(Spree::Fulfillment).to receive(:provider).and_return(Spree::TestingSupport::LabelProvider.new)
    end

    it 'refunds a purchased label and drops its unshipped consignment' do
      label = label_with_delivery(source: 'purchased')

      patch :refund, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('refunded')
      expect(label.reload.delivery).to be_nil
    end

    it 'refuses an uploaded label' do
      label = Spree::ShippingLabel.create!(
        status: 'purchased',
        carrier: 'ups',
        service: 'Ground',
        tracking_number: '1Z879E93034682',
        cost: 7.25,
        currency: 'USD',
        format: 'pdf',
        source: 'uploaded',
        external_id: nil,
        owner: fulfillment
      )

      patch :refund, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes an uploaded label and its consignment' do
      label = label_with_delivery(source: 'uploaded')

      delete :destroy, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::ShippingLabel.exists?(label.id)).to be(false)
    end

    it 'refuses to delete a purchased label' do
      label = Spree::ShippingLabel.create!(
        source: 'purchased',
        status: 'purchased',
        carrier: 'ups',
        service: 'Ground',
        tracking_number: '1Z879E93034683',
        external_id: 'shp_3',
        cost: 7.25,
        currency: 'USD',
        format: 'pdf',
        owner: fulfillment
      )

      delete :destroy, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    # A journey that happened is a fact, so the consignment survives — but the
    # wrong PDF still has to be removable, or a merchant is stuck with it.
    it 'keeps the consignment once the parcel has shipped, and still deletes the label' do
      label = label_with_delivery(source: 'uploaded')
      fulfillment.update!(status: 'fulfilled', fulfilled_at: Time.current)

      delete :destroy, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, id: label.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::ShippingLabel.exists?(label.id)).to be(false)
      expect(fulfillment.reload.deliveries).to be_present
    end
  end

  describe 'return labels' do
    let(:return_record) do
      Spree::Return.create!(
        order: spree_orders(:shipped), store: store, stock_location: spree_stock_locations(:warehouse),
        return_line_items_attributes: [{
          fulfillment_item: spree_fulfillment_items(:shipped), line_item: spree_line_items(:shipped), quantity: 1
        }]
      )
    end

    it 'records an uploaded label on the return' do
      post :create, params: {
        order_id: return_record.order.prefixed_id, return_id: return_record.prefixed_id,
        file_signed_id: signed_file, tracking_number: 'RET-1'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['owner_type']).to eq('return')
      expect(json_response['download_url']).to include('/returns/')
      expect(return_record.reload.active_shipping_label).to be_present
    end
  end

  it 'answers 404 for a fulfillment on another store order' do
    other = Spree::Order.create!(email: 'buyer@example.com', store: spree_stores(:other), status: 'placed', completed_at: Time.current)
    other.fulfillments.create!(stock_location: spree_stock_locations(:warehouse))

    get :index, params: { order_id: other.prefixed_id, fulfillment_id: other.fulfillments.first.prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end

  describe 'permission enforcement' do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }

    before do
      allow_any_instance_of(Spree::Fulfillment).to receive(:provider).and_return(Spree::TestingSupport::LabelProvider.new)
      fulfillment.deliveries.destroy_all
    end

    context 'with a key holding only write_orders' do
      let(:scopes) { %w[write_orders] }

      it 'forbids buying a label' do
        expect {
          post :create, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json
        }.not_to change(Spree::ShippingLabel, :count)

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('write_fulfillments')
      end
    end

    context 'with a key holding write_fulfillments' do
      let(:scopes) { %w[write_fulfillments] }

      it 'buys a label' do
        post :create, params: { order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id }, as: :json

        expect(response).to have_http_status(:created)
      end
    end
  end
end
