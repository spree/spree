require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Orders::InvoicesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: user) } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
    create_invoice(order, number: 'INV-2026-0001')
    create_invoice(order, number: 'REC-2026-0001', kind: 'receipt')
  end

  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }

  def create_invoice(order, number:, kind: 'invoice')
    Spree::Invoice.create!(
      order: order, store: store, issuer: issuer, kind: kind, source: 'uploaded', number: number,
      issued_on: Date.current, currency: 'USD', total: 100, net_total: 81.30, tax_total: 18.70,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: "#{number}.pdf", content_type: 'application/pdf' }
    )
  end

  describe 'GET #index' do
    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { order_id: order.prefixed_id }, as: :json }
    end

    it 'hides staff-only fields' do
      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(json_response['data'].first.keys).not_to include('source', 'sent_at', 'uploaded_by_id', 'metadata')
    end

    it 'shows amounts to a buyer the storefront no longer shows prices to' do
      store.default_channel.update!(preferred_storefront_access: 'company_required')

      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(json_response['data'].first['total']).to be_present
    end

    it "lists a guest order's invoices for the holder of its token" do
      guest_order = spree_orders(:other_placed).tap { |order| order.update!(customer: nil) }
      guest_invoice = create_invoice(guest_order, number: 'INV-2026-0002')
      request.headers['Authorization'] = nil
      request.headers['x-spree-token'] = guest_order.token

      get :index, params: { order_id: guest_order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([guest_invoice.prefixed_id])
    end
  end
end
