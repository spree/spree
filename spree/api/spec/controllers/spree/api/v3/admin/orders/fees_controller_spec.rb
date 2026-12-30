require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::FeesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:placed) }
  let(:line_item) { order.line_items.first }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:fee) { Spree::Fee.create!(order: order, amount: 5, label: 'Handling', kind: 'handling') }

    it 'lists fee rows' do
      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].length).to eq(1)
      expect(json_response['data'].first['label']).to eq('Handling')
      expect(json_response['data'].first['amount']).to eq('5.00')
    end
  end

  describe 'POST #create' do
    it 'creates an order-level fee and re-sums totals' do
      original_total = order.total

      post :create, params: { order_id: order.prefixed_id, label: 'Gift wrap', amount: '4.00', kind: 'gift_wrap' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['label']).to eq('Gift wrap')
      expect(json_response['line_item_id']).to be_nil
      expect(order.reload.total).to eq(original_total + 4)
      expect(order.fee_total).to eq(4)
    end

    it 'creates a line-item fee' do
      post :create, params: {
        order_id: order.prefixed_id, line_item_id: line_item.prefixed_id, label: 'Restocking', amount: '2.00'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['line_item_id']).to eq(line_item.prefixed_id)
      expect(json_response['kind']).to eq('surcharge')
    end

    it 'rejects a negative amount' do
      post :create, params: { order_id: order.prefixed_id, label: 'Credit', amount: '-3.00' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects an unknown kind' do
      post :create, params: { order_id: order.prefixed_id, label: 'Mystery', amount: '3.00', kind: 'nonsense' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  # A placed order's fee is an order change, so it is recorded and waits for
  # no other open change; a draft's is written directly.
  describe 'on a placed order' do
    let(:fulfillment) { order.fulfillments.first }

    it 'records each write as a confirmed order change' do
      post :create, params: { order_id: order.prefixed_id, label: 'Gift wrap', amount: '3.50', kind: 'gift_wrap' }, as: :json
      fee = order.fees.sole
      patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, label: 'Gift wrap', amount: '4.00' }, as: :json
      delete :destroy, params: { order_id: order.prefixed_id, id: fee.prefixed_id }, as: :json

      actions = order.order_changes.order(:id).map { |change| change.actions.sole }
      expect(actions.map { |action| [action.kind, action.label, action.amount, action.fee_kind] }).to eq(
        [['add_fee', 'Gift wrap', 3.5, 'gift_wrap'], ['update_fee', 'Gift wrap', 4, nil], ['remove_fee', 'Gift wrap', 4, 'gift_wrap']]
      )
      expect(order.order_changes.pluck(:status).uniq).to eq(['confirmed'])
      expect(order.order_changes.map(&:requested_by).uniq).to eq([admin_user])
      expect(order.reload.fees).to be_empty
    end

    it 'creates a fee on a fulfillment' do
      post :create, params: {
        order_id: order.prefixed_id, fulfillment_id: fulfillment.prefixed_id, label: 'Crate', amount: '2.00', kind: 'handling'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response).to include('fulfillment_id' => fulfillment.prefixed_id, 'line_item_id' => nil, 'kind' => 'handling')
    end

    it 'is refused while another change to the order is open' do
      fee = Spree::Fee.create!(order: order, amount: 5, label: 'Handling', kind: 'handling')
      Spree::OrderChanges::Begin.call(order: order)

      post :create, params: { order_id: order.prefixed_id, label: 'Gift wrap', amount: '1.00' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
      expect(json_response['error']['message']).to match(/another change/i)

      delete :destroy, params: { order_id: order.prefixed_id, id: fee.prefixed_id }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(order.reload.fees).to contain_exactly(fee)
    end

    it 'names the fields a refusal is about as a draft does' do
      post :create, params: { order_id: order.prefixed_id, label: '', amount: '-3.00', kind: 'nonsense' }, as: :json

      expect(json_response['error']['details'].keys).to contain_exactly('label', 'amount', 'kind')
      expect(order.order_changes).to be_empty
    end

    it 'refuses a cleared field and records nothing for an update that changes nothing' do
      fee = Spree::Fee.create!(order: order, amount: 5, label: 'Handling', kind: 'handling')

      patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, label: '', amount: '1.00' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)

      patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, label: 'Handling', amount: '5.00' }, as: :json
      expect(response).to have_http_status(:ok)
      expect([fee.reload.label, fee.amount]).to eq(['Handling', 5])
      expect(order.order_changes).to be_empty
    end

    it 'compares and records the fee as it is once the order is locked' do
      fee = Spree::Fee.create!(order: order, amount: 5, label: 'Handling', kind: 'handling')
      # Another request changes the fee after this one loaded it.
      allow(controller).to receive(:with_order_lock).and_wrap_original do |original, &block|
        Spree::Fee.where(id: fee.id).update_all(amount: 8)
        original.call(&block)
      end

      patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, amount: '5.00' }, as: :json
      expect(fee.reload.amount).to eq(5)

      delete :destroy, params: { order_id: order.prefixed_id, id: fee.prefixed_id }, as: :json
      removal = order.order_changes.order(:id).last.actions.sole
      expect([removal.kind, removal.amount]).to eq(['remove_fee', 8])
    end

    context 'when an extension permits its own fee attribute' do
      around do |example|
        permitted = Spree::Fee.additional_permitted_attributes
        Spree::Fee.additional_permitted_attributes += [{ metadata: {} }]
        example.run
      ensure
        Spree::Fee.additional_permitted_attributes = permitted
      end

      it 'writes it on create and on update' do
        post :create, params: { order_id: order.prefixed_id, label: 'Crate', amount: '2.00', metadata: { cost_center: 'A1' } }, as: :json
        fee = order.fees.sole
        expect(fee.metadata).to eq({ 'cost_center' => 'A1' })

        patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, amount: '3.00', metadata: { cost_center: 'B2' } }, as: :json
        expect([fee.reload.amount, fee.metadata]).to eq([3, { 'cost_center' => 'B2' }])

        # Re-sums the order too: an extension may price the fee from its attribute.
        total = order.reload.total
        order.update_column(:total, 0)
        patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, metadata: { cost_center: 'C3' } }, as: :json
        expect(fee.reload.metadata).to eq({ 'cost_center' => 'C3' })
        expect(order.reload.total).to eq(total)

        # Nothing to record, but refused like any other write.
        Spree::OrderChanges::Begin.call(order: order)
        patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, metadata: { note: 'no' } }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to match(/another change/i)
      end
    end

    it 'leaves a draft order without a change record' do
      draft = spree_orders(:draft)

      post :create, params: { order_id: draft.prefixed_id, label: 'Gift wrap', amount: '1.00' }, as: :json

      expect(response).to have_http_status(:created)
      expect(draft.order_changes).to be_empty
    end
  end

  describe 'PATCH #update' do
    let!(:fee) { Spree::Fee.create!(order: order, amount: 5, label: 'Handling', kind: 'handling') }

    it 'updates the fee and re-sums totals' do
      order.recalculate_totals!
      with_fee_total = order.reload.total

      patch :update, params: { order_id: order.prefixed_id, id: fee.prefixed_id, amount: '8.00' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(fee.reload.amount).to eq(8)
      expect(order.reload.total).to eq(with_fee_total + 3)
    end
  end

  describe 'DELETE #destroy' do
    let!(:fee) { Spree::Fee.create!(order: order, amount: 5, label: 'Handling', kind: 'handling') }

    it 'removes the fee and re-sums totals' do
      order.recalculate_totals!
      with_fee_total = order.reload.total

      delete :destroy, params: { order_id: order.prefixed_id, id: fee.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(order.reload.total).to eq(with_fee_total - 5)
    end
  end
end
