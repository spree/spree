require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::RefundsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:ready_to_ship) }
  let!(:payment) { order.payments.first }
  let!(:refund_reason) { Spree::RefundReason.create!(name: 'Refund for return 1') }

  def received_return(name)
    Spree::Return.create!(
      order: spree_orders(name), store: store, stock_location: spree_stock_locations(:warehouse),
      status: 'received', approved_at: 1.day.ago, received_at: Time.current,
      return_line_items_attributes: [{
        fulfillment_item: spree_fulfillment_items(name), line_item: spree_line_items(name), quantity: 1, received_quantity: 1
      }]
    )
  end

  before do
    request.headers.merge!(headers)
  end

  describe 'GET #index' do
    let!(:refund) do
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: payment,
        amount: 10.0
      )
    end

    it 'returns refunds for the order' do
      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].length).to eq(1)
    end
  end

  describe 'POST #create' do
    it 'creates a refund' do
      expect {
        post :create, params: {
          order_id: order.prefixed_id,
          payment_id: payment.prefixed_id,
          refund_reason_id: refund_reason.prefixed_id,
          amount: '5.00'
        }, as: :json
      }.to change(Spree::Refund, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['amount']).to eq('5.00')
    end

    it 'refuses a refund with no amount rather than refunding the whole payment' do
      expect {
        post :create, params: { order_id: order.prefixed_id, payment_id: payment.prefixed_id }, as: :json
      }.not_to change(Spree::Refund, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']).to have_key('amount')
    end

    context 'for a return' do
      let!(:order) { spree_orders(:shipped) }
      let!(:return_record) { received_return(:shipped) }

      def refund_return(amount: return_record.refundable_total.to_s, originator_id: return_record.prefixed_id)
        post :create, params: {
          order_id: order.prefixed_id,
          payment_id: payment.prefixed_id,
          originator_id: originator_id,
          amount: amount
        }, as: :json
      end

      it 'links the refund to the return and marks it refunded' do
        refund_return

        expect(response).to have_http_status(:created)
        expect(json_response['originator_id']).to eq(return_record.prefixed_id)
        expect(json_response['originator_type']).to eq('return')
        expect(return_record.reload).to be_refunded
        expect(return_record.refunded_at).to be_present
        expect(return_record.refundable_total).to eq(0)
      end

      it 'refuses more than the return is still owed' do
        expect { refund_return(amount: (return_record.refundable_total + 1).to_s) }.not_to change(Spree::Refund, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(return_record.reload).to be_received
      end

      it 'refuses a zero amount without closing the return' do
        refund_return(amount: '0')

        expect(response).to have_http_status(:unprocessable_content)
        expect(return_record.reload).to be_received
      end

      it 'takes the return-processing reason when none is named' do
        Spree::RefundReason.create!(store: store, name: 'Damaged')
        refund_return

        expect(return_record.refunds.sole.reason).to eq(Spree::RefundReason.return_processing_reason(store))
      end

      it 'refuses an OAuth grant that covers refunds but not orders' do
        allow(controller).to receive(:current_oauth_token).and_return(
          instance_double(Spree::OauthAccessToken, scopes: Doorkeeper::OAuth::Scopes.from_array(%w[write_refunds]))
        )

        expect { refund_return }.not_to change(Spree::Refund, :count)

        expect(response).to have_http_status(:forbidden)
        expect(return_record.reload).to be_received
      end

      it 'refuses a return from another order' do
        other_return = received_return(:other_shipped)

        expect { refund_return(originator_id: other_return.prefixed_id) }.not_to change(Spree::Refund, :count)

        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
