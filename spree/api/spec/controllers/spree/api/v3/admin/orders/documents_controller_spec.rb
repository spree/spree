require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::DocumentsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:order) { spree_orders(:placed) }

  before do
    request.headers.merge!(headers)
    ['Signed purchase order', 'Packing list'].each do |label|
      order.order_documents.create!(
        label: label, store: store, file: { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: 'po.pdf', content_type: 'application/pdf' }
      )
    end
  end

  describe 'GET #index' do
    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { order_id: order.prefixed_id }, as: :json }
    end

    it "is a 404 for another store's order" do
      foreign = Spree::Order.create!(email: 'buyer@example.com', store: spree_stores(:other), status: 'placed', completed_at: Time.current)

      get :index, params: { order_id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #update' do
    it 'never replaces the file' do
      document = order.order_documents.first
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("%PDF-1.4\n"), filename: 'other.pdf', content_type: 'application/pdf',
                                                    service_name: Spree.private_storage_service_name)

      patch :update, params: { order_id: order.prefixed_id, id: document.prefixed_id, file_signed_id: blob.signed_id, label: 'Renamed' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(document.reload.label).to eq('Renamed')
      expect(document.file.blob).not_to eq(blob)
    end
  end

  describe 'DELETE #destroy' do
    it 'removes the document' do
      document = order.order_documents.first

      expect {
        delete :destroy, params: { order_id: order.prefixed_id, id: document.prefixed_id }, as: :json
      }.to change(Spree::OrderDocument, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end
  end
end
