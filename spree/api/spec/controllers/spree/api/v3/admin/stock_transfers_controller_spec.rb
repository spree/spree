require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StockTransfersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:store) { Spree::Store.default }
  let!(:source_location) do
    Spree::StockLocation.create!(
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: store,
      name: 'Source'
    )
  end
  let!(:destination_location) do
    Spree::StockLocation.create!(
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: store,
      name: 'Destination'
    )
  end
  let(:variant) { spree_variants(:large_mug) }

  before do
    request.headers.merge!(headers)
    source_location.restock(variant, 50)
  end

  def create_draft(quantity: 5)
    Spree::StockTransfers::Create.call(
      store: store, source_location: source_location, destination_location: destination_location,
      items: [{ variant: variant, quantity_shipped: quantity }]
    ).value
  end

  describe 'GET #index' do
    let!(:transfer) { create_draft }

    it 'returns stock transfers' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |t| t['id'] }).to include(transfer.prefixed_id)
    end

    it 'reports the lifecycle columns the dashboard lists on' do
      get :index, as: :json

      row = json_response['data'].find { |t| t['id'] == transfer.prefixed_id }
      expect(row).to include(
        'status' => 'draft', 'items_count' => 1,
        'quantity_shipped_total' => 5, 'quantity_received_total' => 0, 'editable' => true
      )
    end

    # The table carried no store until 6.0, which left this endpoint reading
    # every tenant's transfers.
    it 'never lists another store’s transfers' do
      other_store = spree_stores(:other)
      other_location = Spree::StockLocation.create!(
        name: 'Location 3',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: other_store
      )
      foreign = Spree::StockTransfers::Create.call(
        store: other_store, source_location: other_location,
        destination_location: Spree::StockLocation.create!(
          name: 'Location 4',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: other_store
        ),
        items: [{ variant: Spree::Product.create!(
          name: 'Product 1',
          sku: 'PRODUCT-1',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: other_store
        ).default_variant, quantity_shipped: 1 }]
      ).value

      get :index, as: :json

      expect(json_response['data'].map { |t| t['id'] }).not_to include(foreign.prefixed_id)
    end

    # The dashboard's search box sends this one predicate for both columns, so
    # a whitelist that covers only `number` would silently return every row.
    context 'searching by number or reference' do
      let!(:referenced) do
        Spree::StockTransfers::Create.call(
          store: store, source_location: source_location,
          destination_location: destination_location, reference: 'PO-4471',
          items: [{ variant: variant, quantity_shipped: 1 }]
        ).value
      end

      it 'matches on the reference' do
        get :index, params: { q: { number_or_reference_cont: 'PO-4471' } }, as: :json

        expect(json_response['data'].map { |t| t['id'] }).to eq([referenced.prefixed_id])
      end

      it 'matches on the number' do
        get :index, params: { q: { number_or_reference_cont: transfer.number } }, as: :json

        expect(json_response['data'].map { |t| t['id'] }).to eq([transfer.prefixed_id])
      end
    end
  end

  describe 'POST #create' do
    let(:base_params) do
      {
        source_location_id: source_location.prefixed_id,
        destination_location_id: destination_location.prefixed_id,
        reference: 'Weekly restock',
        items: [{ variant_id: variant.prefixed_id, quantity_shipped: 5 }]
      }
    end

    # The 5.x endpoint moved stock the instant it was called. It now records a
    # plan, which is the whole point of the lifecycle.
    it 'persists a draft without moving any stock' do
      expect { post :create, params: base_params, as: :json }.
        to change(Spree::StockTransfer, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response).to include('status' => 'draft', 'reference' => 'Weekly restock')
      expect(source_location.stock_level(variant.id).reload.count_on_hand).to eq(50)
      expect(destination_location.stock_level(variant.id)&.count_on_hand.to_i).to eq(0)
    end

    it 'keeps the metadata it is created with, as sent' do
      post :create, params: base_params.merge(metadata: { 'erp_id' => 'prod_UkLWZg9DAJ' }), as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::StockTransfer.find_by_prefix_id(json_response['id']).metadata).to eq('erp_id' => 'prod_UkLWZg9DAJ')
    end

    it 'returns 422 for a line with no quantity' do
      post :create, params: base_params.merge(items: [{ variant_id: variant.prefixed_id, quantity_shipped: 0 }]),
                    as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'returns 404 when the destination location is unknown' do
      post :create, params: base_params.merge(destination_location_id: 'sloc_unknown'), as: :json

      expect(response).to have_http_status(:not_found)
    end

    # An id resolved through the model constant would accept another store's
    # warehouse; read through current_store it is simply not there.
    it "returns 404 for another store's warehouse" do
      foreign_location = Spree::StockLocation.create!(
        name: 'Location 5',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: spree_stores(:other)
      )

      post :create, params: base_params.merge(destination_location_id: foreign_location.prefixed_id), as: :json

      expect(response).to have_http_status(:not_found)
    end

    it "returns 404 for another store's variant" do
      foreign_variant = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      ).default_variant

      expect do
        post :create, params: base_params.merge(
          items: [{ variant_id: foreign_variant.prefixed_id, quantity_shipped: 5 }]
        ), as: :json
      end.not_to change(Spree::StockTransfer, :count)

      expect(response).to have_http_status(:not_found)
    end

    [['a bare string', 'five'], ['an object', { variant_id: 'x', quantity_shipped: 1 }]].each do |shape, items|
      it "refuses a payload whose items is #{shape}" do
        expect do
          post :create, params: base_params.merge(items: items), as: :json
        end.not_to change(Spree::StockTransfer, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']['base']).to include(
          hash_including('code' => 'invalid_items')
        )
      end
    end
  end

  describe 'PATCH #update' do
    let!(:transfer) { create_draft }

    it 'replaces the lines of a draft' do
      other_variant = spree_variants(:large_hoodie)

      patch :update, params: {
        id: transfer.prefixed_id, reference: 'Second attempt',
        items: [{ variant_id: other_variant.prefixed_id, quantity_shipped: 2 }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['reference']).to eq('Second attempt')
      line = transfer.reload.items.sole
      expect(line.variant).to eq(other_variant)
      expect(line.quantity_shipped).to eq(2)
    end

    it 'refuses to rewrite a transfer the warehouse is acting on' do
      Spree::StockTransfers::MarkReady.call(stock_transfer: transfer)

      patch :update, params: { id: transfer.prefixed_id, reference: 'too late' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    # Moving both ends at once would satisfy the same-store validation while
    # leaving the transfer on this store's books.
    it "returns 404 when moving a transfer onto another store's warehouses" do
      other_store = spree_stores(:other)

      patch :update, params: {
        id: transfer.prefixed_id,
        source_location_id: Spree::StockLocation.create!(
          name: 'Location 6',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: other_store
        ).prefixed_id,
        destination_location_id: Spree::StockLocation.create!(
          name: 'Location 7',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: other_store
        ).prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(transfer.reload.source_location).to eq(source_location)
    end
  end

  describe 'the lifecycle actions' do
    let!(:transfer) { create_draft(quantity: 10) }

    it 'marks a draft ready to ship' do
      patch :mark_ready, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('status' => 'ready_to_ship', 'editable' => false)
    end

    it 'takes the units off the source shelf when the van leaves' do
      patch :mark_in_transit, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('in_transit')
      expect(json_response['shipped_at']).to be_present
      expect(source_location.stock_level(variant.id).reload.count_on_hand).to eq(40)
      expect(destination_location.stock_level(variant.id)&.count_on_hand.to_i).to eq(0)
    end

    it 'refuses to cancel an in-transit transfer without a decision' do
      patch :mark_in_transit, params: { id: transfer.prefixed_id }, as: :json

      patch :cancel, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(transfer.reload).to be_in_transit
    end

    it 'puts the units back when the merchant says they came home' do
      patch :mark_in_transit, params: { id: transfer.prefixed_id }, as: :json

      patch :cancel, params: { id: transfer.prefixed_id, on_in_transit: 'restock' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('canceled')
      expect(source_location.stock_level(variant.id).reload.count_on_hand).to eq(50)
    end
    it 'writes off units that never arrived as the reason the transfer closed' do
      patch :mark_in_transit, params: { id: transfer.prefixed_id }, as: :json

      patch :cancel, params: { id: transfer.prefixed_id, on_in_transit: 'write_off', reason: 'stolen' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('status' => 'canceled', 'close_reason' => 'stolen')
      expect(source_location.stock_level(variant.id).reload.count_on_hand).to eq(40)
    end

    it 'takes a packed transfer back to draft' do
      patch :mark_ready, params: { id: transfer.prefixed_id }, as: :json

      patch :mark_draft, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('status' => 'draft', 'editable' => true)
    end

    it 'refuses to take a shipped transfer back to draft' do
      patch :mark_in_transit, params: { id: transfer.prefixed_id }, as: :json

      patch :mark_draft, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'closes a short transfer and keeps what the destination counted in' do
      patch :mark_in_transit, params: { id: transfer.prefixed_id }, as: :json
      Spree::StockTransfers::Receive.call(stock_transfer: transfer.reload,
                                          items: [{ item: transfer.items.sole, quantity_accepted: 8 }])

      patch :close, params: { id: transfer.prefixed_id, reason: 'Two fell off the van' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to include('status' => 'received', 'closed_short' => true,
                                       'close_reason' => 'Two fell off the van')
      expect(destination_location.stock_level(variant.id).reload.count_on_hand).to eq(8)
    end
  end

  describe 'DELETE #destroy' do
    let!(:transfer) { create_draft }

    it 'throws a draft away' do
      expect { delete :destroy, params: { id: transfer.prefixed_id }, as: :json }.
        to change(Spree::StockTransfer, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    # Really gone, not stamped. The soft-delete column exists for the upgrade
    # task's converted receives, whose numbers have to stay findable; a draft
    # nobody sent has nothing to preserve, and `destroy` hard-deletes its lines
    # regardless, which would leave a row that could never be restored intact.
    it 'leaves no soft-deleted row or orphaned lines behind' do
      item_id = transfer.items.sole.id

      delete :destroy, params: { id: transfer.prefixed_id }, as: :json

      expect(Spree::StockTransfer.only_deleted.where(id: transfer.id)).to be_empty
      expect(Spree::StockTransferItem.where(id: item_id)).to be_empty
    end

    # Past draft the transfer describes a box that physically exists.
    it 'refuses to delete a transfer that has shipped' do
      Spree::StockTransfers::MarkInTransit.call(stock_transfer: transfer)

      delete :destroy, params: { id: transfer.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('invalid_status')
    end
  end
end
