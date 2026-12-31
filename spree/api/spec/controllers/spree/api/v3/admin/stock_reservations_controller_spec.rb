require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StockReservationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:other_order) { Spree::Order.create!(email: 'buyer@example.com', store: spree_stores(:other)) }

  let!(:reservation) { reserve(spree_line_items(:draft)) }
  let!(:other_store_reservation) do
    variant = spree_variants(:elsewhere).tap { |elsewhere| elsewhere.update!(track_inventory: false) }
    reserve(Spree::LineItem.create!(order: other_order, variant: variant, quantity: 1, price: 10))
  end

  def reserve(line_item)
    Spree::StockReservation.create!(
      order: line_item.order, line_item: line_item, quantity: 1, expires_at: 5.minutes.from_now,
      stock_level: spree_stock_locations(:warehouse).stock_level_or_create(line_item.variant)
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it 'returns reservations scoped to the current store' do
      subject
      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |r| r['id'] }
      expect(ids).to include(reservation.prefixed_id)
      expect(ids).not_to include(other_store_reservation.prefixed_id)
    end

    it 'serializes reservation with prefixed associations and active flag' do
      subject
      record = json_response['data'].find { |r| r['id'] == reservation.prefixed_id }
      expect(record['stock_level_id']).to eq(reservation.stock_level.prefixed_id)
      expect(record['line_item_id']).to eq(reservation.line_item.prefixed_id)
      expect(record['order_id']).to eq(reservation.order.prefixed_id)
      expect(record['variant_id']).to eq(reservation.stock_level.variant.prefixed_id)
      expect(record['stock_location_id']).to eq(reservation.stock_level.stock_location.prefixed_id)
      expect(record['quantity']).to eq(reservation.quantity)
      expect(record['active']).to be(true)
    end
  end

  describe 'filtering through an order' do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }
    let(:bob_order) { spree_orders(:other_draft) }
    let!(:bob_reservation) { reserve(spree_line_items(:other_draft)) }

    before do
      spree_orders(:draft).update_column(:email, 'alice@example.com')
      bob_order.update_column(:email, 'bob@example.com')
    end

    let(:ids) { json_response['data'].pluck('id') }

    context 'with a key that may read stock but not orders' do
      let(:scopes) { %w[read_stock] }

      it 'ignores a condition on the order' do
        get :index, params: { q: { order_email_start: 'a' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(ids).to contain_exactly(reservation.prefixed_id, bob_reservation.prefixed_id)
      end

      it 'ignores a condition reaching the order through the line item' do
        get :index, params: { q: { line_item_order_email_start: 'a' } }, as: :json

        expect(ids).to contain_exactly(reservation.prefixed_id, bob_reservation.prefixed_id)
      end

      it 'ignores a sort on the order' do
        get :index, params: { sort: '-order_email' }, as: :json
        descending = json_response['data'].pluck('id')
        get :index, params: { sort: 'order_email' }, as: :json

        expect(ids).to eq(descending)
      end
    end

    context 'with a key that may read stock and orders' do
      let(:scopes) { %w[read_stock read_orders] }

      # PostgreSQL refuses to order a DISTINCT list by a column it does not select.
      it 'sorts by a field of the order, alone or after another' do
        %w[-order_email quantity,-order_email].each do |sort|
          get :index, params: { sort: sort }, as: :json

          expect(response).to have_http_status(:ok), sort
          expect(json_response['data'].pluck('id')).to eq([bob_reservation.prefixed_id, reservation.prefixed_id]), sort
        end
      end

      it 'applies the condition' do
        get :index, params: { q: { order_email_start: 'a' } }, as: :json

        expect(ids).to contain_exactly(reservation.prefixed_id)
      end
    end
  end

  describe 'GET #show' do
    subject { get :show, params: { id: reservation.prefixed_id }, as: :json }

    it 'returns the reservation' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(reservation.prefixed_id)
    end

    it 'returns 404 for a reservation in another store' do
      get :show, params: { id: other_store_reservation.prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'write actions are not routed' do
    it 'POST #create has no route' do
      expect { post :create, as: :json }.to raise_error(ActionController::UrlGenerationError)
    end

    it 'PATCH #update has no route' do
      expect { patch :update, params: { id: reservation.prefixed_id }, as: :json }
        .to raise_error(ActionController::UrlGenerationError)
    end

    it 'DELETE #destroy has no route' do
      expect { delete :destroy, params: { id: reservation.prefixed_id }, as: :json }
        .to raise_error(ActionController::UrlGenerationError)
    end
  end
end
