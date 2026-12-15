require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::ReturnsController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { create(:shipped_order, store: store, line_items_count: 2) }
  let(:fulfillment_item) { order.fulfillment_items.first }

  before { request.headers.merge!(headers) }

  def create_return(status: 'requested')
    create(:return, store: store, order: order, status: status)
  end

  describe 'POST #create' do
    it 'opens a return for the requested items' do
      post :create, params: {
        order_id: order.prefixed_id,
        memo: 'Too small',
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('requested')
      expect(json_response['number']).to start_with('RET')
      expect(json_response['memo']).to eq('Too small')
    end

    it 'offers the tax the customer paid with the price' do
      line_item = fulfillment_item.line_item
      create(:tax_line, order: order, line_item: line_item, amount: 1, rate: 0.1, label: 'Sales tax 10%')

      post :create, params: {
        order_id: order.prefixed_id,
        expand: 'return_line_items,return_line_items.tax_lines',
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }]
      }, as: :json

      line = json_response['return_line_items'].sole
      expect(json_response['refund_total']).to eq(Spree::Money::Rounding.format(line_item.price + 1, 'USD'))
      expect(json_response['refund_tax_total']).to eq('1.00')
      expect(line).to include('pre_tax_amount' => Spree::Money::Rounding.format(line_item.price, 'USD'),
                              'additional_tax_total' => '1.00',
                              'refund_amount' => Spree::Money::Rounding.format(line_item.price + 1, 'USD'))
      expect(line['tax_lines'].sole).to include('credit' => true, 'amount' => '1.00', 'return_line_item_id' => line['id'])
    end

    it 'rejects returning more than was fulfilled' do
      post :create, params: {
        order_id: order.prefixed_id,
        items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 99 }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'GET #index' do
    it 'lists returns on the order' do
      create_return

      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].length).to eq(1)
    end
  end

  describe 'GET #show' do
    it 'returns the record with its line items' do
      return_record = create_return

      get :show, params: { order_id: order.prefixed_id, id: return_record.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(return_record.prefixed_id)
      expect(json_response['refund_total']).to be_present
    end

    it 'finds the return by the key the refunding system knows it by' do
      return_record = create_return
      return_record.set_external_id('oms', 'REFUND-1')

      get :show, params: { order_id: order.prefixed_id, id: 'external:oms:REFUND-1' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(return_record.prefixed_id)
      expect(json_response['external_references']).to eq('oms' => 'REFUND-1')
    end

    it 'updates rather than re-creating when the refunding system replays a known key' do
      return_record = create_return
      return_record.set_external_id('oms', 'REFUND-1')

      expect do
        post :create, params: {
          order_id: order.prefixed_id, memo: 'Replayed',
          items: [{ fulfillment_item_id: fulfillment_item.prefixed_id, quantity: 1 }],
          external_references: { oms: 'REFUND-1' }
        }, as: :json
      end.not_to change(Spree::Return, :count)

      expect(response).to have_http_status(:ok)
      expect(return_record.reload.memo).to eq('Replayed')
    end
  end

  describe 'PATCH #update' do
    it 'edits the memo without touching status' do
      return_record = create_return

      patch :update, params: { order_id: order.prefixed_id, id: return_record.prefixed_id, memo: 'Updated' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['memo']).to eq('Updated')
      expect(json_response['status']).to eq('requested')
    end

    it "refuses another store's reason or warehouse" do
      return_record = create_return
      other_store = create(:store)

      patch :update, params: { order_id: order.prefixed_id, id: return_record.prefixed_id,
                               reason_id: create(:return_reason, store: other_store).prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)

      patch :update, params: { order_id: order.prefixed_id, id: return_record.prefixed_id,
                               stock_location_id: create(:stock_location, store: other_store).prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)
    end

    it "sets the store's own reason" do
      return_record = create_return
      reason = create(:return_reason, store: store)

      patch :update, params: { order_id: order.prefixed_id, id: return_record.prefixed_id, reason_id: reason.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(return_record.reload.reason).to eq(reason)
    end
  end

  describe 'PATCH #approve' do
    it 'approves a requested return' do
      return_record = create_return

      patch :approve, params: { order_id: order.prefixed_id, id: return_record.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('approved')
      expect(json_response['approved_at']).to be_present
    end

    it 'refuses a return that is not requested' do
      return_record = create_return(status: 'approved')

      patch :approve, params: { order_id: order.prefixed_id, id: return_record.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #receive' do
    let(:return_record) { create(:approved_return, store: store, order: order) }

    it 'receives everything as requested by default' do
      patch :receive, params: { order_id: order.prefixed_id, id: return_record.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('received')
    end

    # Omitting `items` means "everything as requested"; naming an empty list
    # means the caller named no units, which must not fall through to that.
    it 'refuses an explicitly empty item list rather than receiving everything' do
      line = return_record.return_line_items.first

      patch :receive, params: {
        order_id: order.prefixed_id, id: return_record.prefixed_id, items: []
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(line.reload.received_quantity).to eq(0)
    end

    # A present-but-null `items` is the same statement as an empty list, and
    # must not be iterated — that answered a 500 to a client mistake.
    it 'treats an explicit null item list as naming no units' do
      line = return_record.return_line_items.first

      patch :receive, params: {
        order_id: order.prefixed_id, id: return_record.prefixed_id, items: nil
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(line.reload.received_quantity).to eq(0)
    end

    # The refusal has to be the payload's own: an `items` the caller got wrong
    # must not be reported as "you named no units", and an object shape used to
    # answer a 500, because the message named an attribute a return has not got.
    [['a bare string', 'everything'], ['an object', { return_line_item_id: 'x' }]].each do |shape, items|
      it "refuses an item list that is #{shape}" do
        line = return_record.return_line_items.first

        patch :receive, params: {
          order_id: order.prefixed_id, id: return_record.prefixed_id, items: items
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']['base']).to include(
          hash_including('code' => 'invalid_items')
        )
        expect(line.reload.received_quantity).to eq(0)
      end
    end

    it 'records a partial, non-resellable receipt' do
      line = return_record.return_line_items.first

      patch :receive, params: {
        order_id: order.prefixed_id,
        id: return_record.prefixed_id,
        items: [{ return_line_item_id: line.prefixed_id, quantity: 1, resellable: false }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(line.reload.received_quantity).to eq(1)
      expect(line.resellable).to be(false)
    end

    context 'with a line of three units' do
      let(:line) { return_record.return_line_items.first }
      let(:stock_level) { return_record.stock_location.stock_level_or_create(line.variant) }

      before do
        fulfillment_item.update_columns(quantity: 3)
        line.update!(quantity: 3, pre_tax_amount: 75)
      end

      def receive_items(items)
        patch :receive, params: {
          order_id: order.prefixed_id, id: return_record.prefixed_id, items: items, expand: 'return_line_items'
        }, as: :json
      end

      it 'receives part of the line as resellable and the rest as not, keeping the whole refund' do
        expect do
          receive_items([
            { return_line_item_id: line.prefixed_id, quantity: 2, resellable: true },
            { return_line_item_id: line.prefixed_id, quantity: 1, resellable: 'false' }
          ])
        end.to change { stock_level.reload.count_on_hand }.by(2)

        expect(response).to have_http_status(:ok)
        expect(json_response['status']).to eq('received')
        expect(json_response['refund_total']).to eq('75.00')
        expect(json_response['return_line_items'].first).to include(
          'received_quantity' => 3, 'resellable_quantity' => 2, 'resellable' => false
        )
      end

      it 'receives the rest of the line later and refunds every unit' do
        receive_items([{ return_line_item_id: line.prefixed_id, quantity: 1 }])
        expect(json_response['refund_total']).to eq('25.00')

        receive_items([{ return_line_item_id: line.prefixed_id, quantity: 2, resellable: false }])

        expect(response).to have_http_status(:ok)
        expect(json_response['refund_total']).to eq('75.00')
        expect(json_response['return_line_items'].first).to include(
          'received_quantity' => 3, 'resellable_quantity' => 1, 'resellable' => false
        )
      end

      it 'refuses to receive more units than are still to come' do
        receive_items([{ return_line_item_id: line.prefixed_id, quantity: 2 }])
        receive_items([{ return_line_item_id: line.prefixed_id, quantity: 2 }])

        expect(response).to have_http_status(:unprocessable_content)
        expect(line.reload.received_quantity).to eq(2)
      end
    end
  end

  describe 'PATCH #refund' do
    let(:return_record) { create(:received_return, store: store, order: order) }

    it 'refunds to store credit' do
      patch :refund, params: {
        order_id: order.prefixed_id,
        id: return_record.prefixed_id,
        refund_method: 'store_credit'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('refunded')
      expect(Spree::StoreCredit.find_by(originator: return_record)).to be_present
    end

    # Directive 2011/83/EU, Article 13: the delivery goes back with the goods.
    it 'refunds the delivery with the goods' do
      order.fulfillments.first.update_columns(cost: 5, adjustment_total: 0)
      goods = return_record.refund_total

      patch :refund, params: {
        order_id: order.prefixed_id,
        id: return_record.prefixed_id,
        refund_method: 'store_credit',
        delivery_amount: '5.00'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['delivery_refund_total']).to eq('5.00')
      expect(json_response['refund_total']).to eq(Spree::Money::Rounding.format(goods + 5, 'USD'))
      expect(json_response['delivery_refundable_total']).to eq('5.00')
      expect(Spree::StoreCredit.find_by(originator: return_record).amount).to eq(goods + 5)
    end

    it 'refuses more delivery than the order charged' do
      order.fulfillments.first.update_columns(cost: 5, adjustment_total: 0)

      patch :refund, params: {
        order_id: order.prefixed_id,
        id: return_record.prefixed_id,
        refund_method: 'store_credit',
        delivery_amount: '5.01'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(return_record.reload).to be_received
    end

    # Settling a return is `orders` work; paying the customer back is the
    # `refunds` key's, as on the nested refunds endpoint.
    context 'with a key that may handle orders but not refund them' do
      let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: %w[write_orders]) }
      let(:headers) { api_key_headers }

      it 'refuses to refund' do
        patch :refund, params: {
          order_id: order.prefixed_id,
          id: return_record.prefixed_id,
          refund_method: 'store_credit'
        }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_permission']).to eq('write_refunds')
        expect(Spree::StoreCredit.find_by(originator: return_record)).to be_nil
      end
    end

    context 'with a key that may refund' do
      let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: %w[write_orders write_refunds]) }
      let(:headers) { api_key_headers }

      it 'refunds to store credit issued by the key' do
        patch :refund, params: {
          order_id: order.prefixed_id,
          id: return_record.prefixed_id,
          refund_method: 'store_credit'
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(Spree::StoreCredit.find_by(originator: return_record).created_by).to eq(secret_api_key)
      end
    end

    it 'rejects an unknown refund method' do
      patch :refund, params: {
        order_id: order.prefixed_id,
        id: return_record.prefixed_id,
        refund_method: 'crypto'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    # A workflow rejects with a symbol. The operator has to be told what went
    # wrong, not handed `refund_exceeds_balance`.
    it 'explains a refund larger than the return is owed' do
      patch :refund, params: {
        order_id: order.prefixed_id,
        id: return_record.prefixed_id,
        amount: '10000.00',
        refund_method: 'store_credit'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.refund_exceeds_balance'))
      expect(json_response['error']['message']).not_to include('refund_exceeds_balance')
    end
  end

  describe 'PATCH #cancel' do
    it 'cancels a requested return' do
      return_record = create_return

      patch :cancel, params: { order_id: order.prefixed_id, id: return_record.prefixed_id, reason: 'Changed mind' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('canceled')
    end

    it 'refuses a return that was already received' do
      return_record = create(:received_return, store: store, order: order)

      patch :cancel, params: { order_id: order.prefixed_id, id: return_record.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'store isolation' do
    it 'does not expose an order from another store' do
      other_order = create(:shipped_order, store: create(:store))

      get :index, params: { order_id: other_order.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
