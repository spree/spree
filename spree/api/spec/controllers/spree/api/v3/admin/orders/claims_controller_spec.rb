require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::ClaimsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:shipped_pair) }
  let(:line_item) { order.line_items.first }

  def open_claim(**attributes)
    Spree::Claim.create!(
      order: order, store: store,
      claim_line_items_attributes: [{ line_item: line_item, quantity: 1, refund_amount: line_item.price }], **attributes
    )
  end

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    it 'opens a claim' do
      post :create, params: {
        order_id: order.prefixed_id,
        memo: 'Arrived cracked',
        items: [{ line_item_id: line_item.prefixed_id, quantity: 1, description: 'Cracked screen' }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('open')
      expect(json_response['number']).to start_with('CLM')
    end

    it 'records a reason from the store' do
      reason = Spree::ClaimReason.create!(name: 'Claim Reason 1', store: store)

      post :create, params: {
        order_id: order.prefixed_id,
        reason_id: reason.prefixed_id,
        items: [{ line_item_id: line_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['reason_id']).to eq(reason.prefixed_id)
    end

    it 'rejects a reason belonging to another store' do
      foreign = Spree::ClaimReason.create!(name: 'Claim Reason 2', store: spree_stores(:other))

      post :create, params: {
        order_id: order.prefixed_id,
        reason_id: foreign.prefixed_id,
        items: [{ line_item_id: line_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #update' do
    it "refuses another store's reason" do
      claim = open_claim

      patch :update, params: { order_id: order.prefixed_id, id: claim.prefixed_id,
                               reason_id: Spree::ClaimReason.create!(
                                 name: 'Claim Reason 3',
                                 store: spree_stores(:other)
                               ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #approve' do
    it 'approves an open claim' do
      claim = open_claim

      patch :approve, params: { order_id: order.prefixed_id, id: claim.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('approved')
    end
  end

  describe 'PATCH #resolve' do
    let(:claim) { open_claim(status: 'approved', approved_at: Time.current) }

    it 'resolves with a store credit refund' do
      patch :resolve, params: {
        order_id: order.prefixed_id,
        id: claim.prefixed_id,
        resolution: 'refund',
        refund_method: 'store_credit'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('resolved')
      expect(json_response['resolution']).to eq('refund')
      expect(Spree::StoreCredit.find_by(originator: claim)).to be_present
    end

    context 'with a key that may handle orders but not refund them' do
      let(:secret_api_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_orders]
        )
      end
      let(:headers) { api_key_headers }

      it 'refuses a refund resolution' do
        patch :resolve, params: { order_id: order.prefixed_id, id: claim.prefixed_id, resolution: 'refund', refund_method: 'store_credit' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permission']).to eq('write_refunds')
      end
    end

    # A claim opened without per-item amounts has nothing to refund; the
    # dashboard collects them at creation, and the API says so plainly.
    it 'refuses a refund when no amount was recorded on the claim' do
      empty = open_claim
      empty.claim_line_items.each { |line| line.update!(refund_amount: 0) }
      Spree::Claims::Approve.call(claim: empty)

      patch :resolve, params: {
        order_id: order.prefixed_id,
        id: empty.prefixed_id,
        resolution: 'refund'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'leaves the claim approved when the order has no captured payment to refund' do
      order.payments.update_all(status: 'pending')

      patch :resolve, params: {
        order_id: order.prefixed_id,
        id: claim.prefixed_id,
        resolution: 'refund',
        refund_method: 'original_payment'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      claim.reload
      expect(claim.status).to eq('approved')
      expect([claim.resolution, claim.resolved_at]).to eq([nil, nil])
    end

    # The merchant decides what to send when resolving, so a claim opened
    # without replacement flags can still be resolved with one.
    it 'sends a replacement for the lines chosen at resolve time' do
      line = claim.claim_line_items.first
      line.update!(send_replacement: false)
      line.variant.stock_levels.first&.set_count_on_hand(10)

      patch :resolve, params: {
        order_id: order.prefixed_id,
        id: claim.prefixed_id,
        resolution: 'replacement',
        replacement_line_item_ids: [line.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('resolved')
      expect(line.reload.send_replacement).to be(true)
    end

    it 'rejects an unknown resolution' do
      patch :resolve, params: {
        order_id: order.prefixed_id,
        id: claim.prefixed_id,
        resolution: 'apologize'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #deny' do
    it 'denies an open claim with a reason' do
      claim = open_claim

      patch :deny, params: {
        order_id: order.prefixed_id,
        id: claim.prefixed_id,
        reason: 'Outside warranty'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('denied')
    end
  end
end
