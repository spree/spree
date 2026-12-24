require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::InvoicesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:order) { spree_orders(:placed) }
  let!(:invoice) { create_invoice('INV-1', order: order, total: 100) }
  let!(:credit_note) { create_invoice('CN-1', order: order, original_invoice: invoice, kind: 'credit_note', total: -20) }

  def issuer_for(store)
    store.business_entities.default.first || Spree::BusinessEntity.create!(name: 'Acme GmbH', store: store)
  end

  def create_invoice(number, order: nil, store: self.store, **attributes)
    Spree::Invoice.create!(
      number: number, order: order, store: store, issuer: issuer_for(store), source: 'uploaded',
      issued_on: Date.current, currency: 'USD', kind: 'invoice',
      file: { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: "#{number}.pdf", content_type: 'application/pdf' },
      **attributes
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the store\'s invoices and credit notes' do
      get :index, as: :json

      expect(json_response['data'].pluck('id')).to contain_exactly(invoice.prefixed_id, credit_note.prefixed_id)
    end

    it 'filters by kind' do
      get :index, params: { q: { kind_eq: 'credit_note' } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([credit_note.prefixed_id])
    end

    it 'does not leak another store' do
      other_store = spree_stores(:other)
      other = create_invoice(
        'INV-1', order: Spree::Order.create!(email: 'buyer@example.com', store: other_store), store: other_store, total: 100
      )

      get :index, as: :json

      expect(json_response['data'].pluck('id')).not_to include(other.prefixed_id)
    end

    context 'with a key that may read orders but not payouts' do
      let(:caller_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )
      end
      let!(:commission) do
        create_invoice('INV-2', total: 100, seller_payout: Spree::SellerPayout.create!(
          seller: spree_sellers(:newcomer),
          currency: 'USD',
          amount: 20,
          provider: 'Spree::PayoutProvider::System',
          store: store
        ))
      end

      before do
        request.headers['Authorization'] = nil
        request.headers['x-spree-api-key'] = caller_key.plaintext_token
      end

      it 'leaves commission invoices out of the list and refuses to open one' do
        get :index, as: :json
        expect(json_response['data'].pluck('id')).not_to include(commission.prefixed_id)

        get :show, params: { id: commission.prefixed_id }, as: :json
        expect(response.status).to be_in([403, 404])
      end
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { expand: 'order' }, as: :json }
    end
  end

  describe 'POST #resend' do
    it 'asks for the invoice to be emailed again', :events do
      allow(Spree::Events).to receive(:publish).and_call_original

      post :resend, params: { id: invoice.prefixed_id }, as: :json

      expect(response).to have_http_status(:accepted)
      expect(Spree::Events).to have_received(:publish).with('invoice.delivery_requested', any_args)
    end
  end
end
