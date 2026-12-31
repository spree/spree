require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::DiscountsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:placed) }
  let(:line_item) { order.line_items.first }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:manual_discount) do
      Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual')
    end

    it 'lists typed discount rows' do
      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].length).to eq(1)
      expect(json_response['data'].first['label']).to eq('Loyalty')
      expect(json_response['data'].first['kind']).to eq('manual')
      expect(json_response['data'].first['line_item_id']).to eq(line_item.prefixed_id)
    end
  end

  describe 'POST #create' do
    it 'creates a line-item discount and re-sums totals' do
      original_total = order.total

      post :create, params: {
        order_id: order.prefixed_id,
        line_item_id: line_item.prefixed_id,
        label: 'Appeasement',
        value: '3.00',
        value_type: 'flat'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['data'].length).to eq(1)
      expect(json_response['data'].first['amount']).to eq('-3.00')
      expect(order.reload.total).to eq(original_total - 3)
    end

    it 'takes the value only as `value`, not the retired `amount` spelling' do
      expect do
        post :create, params: { order_id: order.prefixed_id, label: 'Appeasement', amount: '3.00' }, as: :json
      end.not_to(change { order.discounts.count })

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'distributes an order-level discount across line items' do
      post :create, params: {
        order_id: order.prefixed_id,
        label: 'Order apology',
        value: '4.00',
        value_type: 'flat'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['data'].sum { |row| BigDecimal(row['amount']) }).to eq(-4)
      expect(json_response['data']).to all(include('kind' => 'manual'))
    end

    it 'supports percent discounts' do
      post :create, params: {
        order_id: order.prefixed_id,
        line_item_id: line_item.prefixed_id,
        label: 'Percent off',
        value: '50',
        value_type: 'percent'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(BigDecimal(json_response['data'].first['amount'])).to eq(-(line_item.amount / 2).round(2))
    end

    it 'rejects a non-positive value' do
      post :create, params: { order_id: order.prefixed_id, label: 'Bad', value: -5 }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  # A placed order's discount is an order change, so it is recorded and
  # waits for no other open change; a draft's is written directly.
  describe 'on a placed order' do
    it 'records each write as a confirmed order change' do
      post :create, params: { order_id: order.prefixed_id, label: 'Appeasement', value: '1.00' }, as: :json
      discount = order.discounts.manual.first
      patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, amount: '-0.50' }, as: :json
      delete :destroy, params: { order_id: order.prefixed_id, id: discount.prefixed_id }, as: :json

      expect(order.order_changes.map { |change| change.actions.sole.kind }).
        to contain_exactly('add_discount', 'update_discount', 'remove_discount')
      expect(order.order_changes).to all(be_confirmed)
      expect(order.reload.discounts.manual).to be_empty
    end

    it 'is refused while another change to the order is open' do
      Spree::OrderChanges::Begin.call(order: order)

      post :create, params: { order_id: order.prefixed_id, label: 'Appeasement', value: '1.00' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
      expect(json_response['error']['message']).to match(/another change/i)
      expect(order.discounts).to be_empty
    end

    it 'refuses a blank label as a draft does' do
      discount = Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual')

      patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, label: '', amount: '-1.00' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(discount.reload.label).to eq('Loyalty')
      expect(discount.amount).to eq(-2)
    end

    it 'never stringifies a label that is not a string' do
      discount = Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual')

      patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, label: { a: 1 }, amount: '-1.00' }, as: :json

      expect(discount.reload.label).to eq('Loyalty')
    end

    context 'with a discount on the order' do
      let!(:discount) do
        Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual')
      end

      it 'records only what an update changes, and nothing when it changes nothing' do
        patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, label: 'Loyalty', amount: '-2.00' }, as: :json
        expect(response).to have_http_status(:ok)
        expect(order.order_changes).to be_empty

        patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, label: 'Loyalty', amount: '-1.00' }, as: :json
        action = order.order_changes.sole.actions.sole
        expect([action.label, action.amount]).to eq(['Loyalty', -1])
      end

      it 'compares and records the discount as it is once the order is locked' do
        # Another request changes the discount after this one loaded it.
        allow(controller).to receive(:with_order_lock).and_wrap_original do |original, &block|
          Spree::Discount.where(id: discount.id).update_all(amount: -1)
          original.call(&block)
        end

        patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, amount: '-2.00' }, as: :json
        expect(discount.reload.amount).to eq(-2)

        delete :destroy, params: { order_id: order.prefixed_id, id: discount.prefixed_id }, as: :json
        removal = order.order_changes.order(:id).last.actions.sole
        expect([removal.kind, removal.label, removal.amount]).to eq(['remove_discount', 'Loyalty', -1])
      end

      context 'when an extension permits its own discount attribute' do
        around do |example|
          permitted = Spree::Discount.additional_permitted_attributes
          Spree::Discount.additional_permitted_attributes += [{ metadata: {} }]
          example.run
        ensure
          Spree::Discount.additional_permitted_attributes = permitted
        end

        it 'writes it with or without a recorded change' do
          patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, amount: '-1.00', metadata: { reason: 'late' } }, as: :json
          expect([discount.reload.amount, discount.metadata]).to eq([-1, { 'reason' => 'late' }])

          patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, metadata: { reason: 'lost' } }, as: :json
          expect(discount.reload.metadata).to eq({ 'reason' => 'lost' })

          # Nothing to record, but refused like any other write.
          Spree::OrderChanges::Begin.call(order: order)
          patch :update, params: { order_id: order.prefixed_id, id: discount.prefixed_id, metadata: { note: 'no' } }, as: :json
          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['message']).to match(/another change/i)
        end
      end
    end

    it 'leaves a draft order without a change record' do
      draft = spree_orders(:draft)

      post :create, params: { order_id: draft.prefixed_id, label: 'Appeasement', value: '1.00' }, as: :json

      expect(response).to have_http_status(:created)
      expect(draft.order_changes).to be_empty
    end
  end

  describe 'PATCH #update' do
    let!(:manual_discount) do
      Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual')
    end

    it 'updates a manual discount' do
      patch :update, params: { order_id: order.prefixed_id, id: manual_discount.prefixed_id, label: 'Renamed' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(manual_discount.reload.label).to eq('Renamed')
    end

    it 'refuses to edit promotion-sourced rows' do
      manual_discount.update_columns(kind: 'promotion')

      patch :update, params: { order_id: order.prefixed_id, id: manual_discount.prefixed_id, label: 'Nope' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('discount_not_editable')
    end
  end

  describe 'DELETE #destroy' do
    let!(:manual_discount) do
      Spree::Discount.create!(order: order, line_item: line_item, amount: -2, label: 'Loyalty', kind: 'manual')
    end

    it 'removes the row and re-sums totals' do
      order.recalculate_totals!
      with_discount_total = order.reload.total

      delete :destroy, params: { order_id: order.prefixed_id, id: manual_discount.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(order.reload.total).to eq(with_discount_total + 2)
      expect(Spree::Discount.exists?(manual_discount.id)).to be(false)
    end
  end
end
