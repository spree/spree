require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StockLevelsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:stock_location) { spree_stock_locations(:shop) }
  let!(:variant) { spree_variants(:large_mug) }
  let!(:stock_level) { Spree::StockLevel.create!(variant: variant, stock_location: stock_location, count_on_hand: 10) }

  before { request.headers.merge!(headers) }

  describe "a variant's purchase cost" do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }
    let!(:cheap_variant) { spree_variants(:poster).tap { |poster| poster.update_columns(cost_price: 1, cost_currency: 'USD') } }
    let!(:cheap_level) do
      cheap_variant.stock_levels.find_by(stock_location: stock_location) ||
        Spree::StockLevel.create!(variant: cheap_variant, stock_location: stock_location)
    end

    before { variant.update_columns(cost_price: 50, cost_currency: 'USD') }

    let(:ids) { json_response['data'].pluck('id') }
    # The fixtures stock both variants in other locations too.
    let(:here) { { stock_location_id_eq: stock_location.prefixed_id } }

    context 'with a key that may read stock but not products' do
      let(:scopes) { %w[read_stock] }

      it 'ignores a condition on it' do
        get :index, params: { q: here.merge(variant_sku_in: [variant.sku, cheap_variant.sku], variant_cost_price_gt: 10) }, as: :json

        expect(ids).to contain_exactly(stock_level.prefixed_id, cheap_level.prefixed_id)
      end

      it 'leaves it out of an expanded variant' do
        get :index, params: { q: here.merge(variant_sku_eq: variant.sku), expand: 'variant' }, as: :json

        row = json_response['data'].find { |level| level['id'] == stock_level.prefixed_id }
        expect(row['variant']['sku']).to eq(variant.sku)
        expect(row['variant']['cost_price']).to be_nil
      end

      it 'still searches by SKU' do
        get :index, params: { q: here.merge(variant_sku_eq: cheap_variant.sku) }, as: :json

        expect(ids).to eq([cheap_level.prefixed_id])
      end
    end

    context 'with a key that may read stock and products' do
      let(:scopes) { %w[read_stock read_products] }

      it 'applies the condition' do
        get :index, params: { q: here.merge(variant_sku_in: [variant.sku, cheap_variant.sku], variant_cost_price_gt: 10) }, as: :json

        expect(ids).to eq([stock_level.prefixed_id])
      end

      it 'shows it in an expanded variant' do
        get :index, params: { q: here.merge(variant_sku_eq: variant.sku), expand: 'variant' }, as: :json

        expect(json_response['data'].first['variant']['cost_price']).to be_present
      end
    end
  end

  describe 'GET #index' do
    it 'returns stock items' do
      get :index, params: { limit: 100 }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |s| s['id'] }).to include(stock_level.prefixed_id)
    end

    it 'reads every figure on the Inventory page from the row' do
      stock_level.update_columns(count_on_hand: 40, allocated_count: 3, reserved_count: 2, incoming_count: 20)

      get :index, params: { limit: 100 }, as: :json

      row = json_response['data'].find { |level| level['id'] == stock_level.prefixed_id }
      expect(row).to include(
        'count_on_hand' => 40, 'allocated_count' => 3, 'reserved_count' => 2,
        'available_count' => 37, 'incoming_count' => 20,
        'stock_location_name' => stock_location.name,
        'product_id' => variant.product.prefixed_id,
        'variant_name' => variant.product.name,
        'variant_sku' => variant.sku
      )
    end

    # No N+1 guard runs in this repo yet, so the page proves it here: the
    # flat row attributes read the location, the variant, its product and
    # both images, and a longer page must not cost more queries than a
    # shorter one.
    it 'costs the same number of queries however long the page is' do
      # The first request of an example pays for lookups later ones have
      # cached, and those are not what is being measured.
      get :index, params: { limit: 3 }, as: :json

      queries_for_three = count_selects { get :index, params: { limit: 3 }, as: :json }

      queries_for_eight = count_selects { get :index, params: { limit: 8 }, as: :json }

      expect(json_response['data'].size).to eq(8)
      expect(queries_for_eight).to eq(queries_for_three)
    end

    def count_selects
      selects = 0
      subscriber = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
        selects += 1 if payload[:sql].match?(/\ASELECT/i) && payload[:name] != 'SCHEMA'
      end
      yield
      selects
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end

    # The Inventory page's quick filters are scopes, not column predicates, so
    # they only work if the model's scope allowlist lets a request reach them.
    it 'filters by the availability scopes the Inventory page sends' do
      stock_level.update_columns(count_on_hand: 10, allocated_count: 2, reserved_count: 3, incoming_count: 4)
      empty = spree_stock_levels(:shirt)
      empty.update_columns(count_on_hand: 0, allocated_count: 0, reserved_count: 0, incoming_count: 0)

      get :index, params: { q: { with_stock_status: ['in_stock'] }, limit: 100 }, as: :json
      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |level| level['id'] }
      expect(ids).to include(stock_level.prefixed_id)
      expect(ids).not_to include(empty.prefixed_id)

      # Several states read as "any of these", which is what the page's
      # multi-select means.
      get :index, params: { q: { with_stock_status: %w[out_of_stock with_incoming] }, limit: 100 }, as: :json
      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |level| level['id'] }).to include(empty.prefixed_id)
      expect(json_response['data'].map { |level| level['id'] }).to include(stock_level.prefixed_id)
    end

    it 'filters by stock_location_id' do
      other_location = create_stock_location(name: 'Location 2')
      _other_item = Spree::StockLevel.create!(variant: variant, stock_location: other_location, count_on_hand: 10)

      get :index, params: { q: { stock_location_id_eq: stock_location.id } }, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |s| s['id'] }
      expect(ids).to include(stock_level.prefixed_id)
    end
  end

  describe 'PATCH #update' do
    it 'updates count_on_hand' do
      patch :update, params: { id: stock_level.prefixed_id, count_on_hand: 42 }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stock_level.reload.count_on_hand).to eq(42)
    end

    # The correction goes in the stock history like every other change, and
    # what it records is the delta — the column follows from it.
    it 'records the edit as an adjustment carrying the delta' do
      count_before = stock_level.count_on_hand

      patch :update, params: { id: stock_level.prefixed_id, count_on_hand: 42 }, as: :json

      movement = stock_level.stock_movements.adjusted.last
      expect(movement.kind).to eq('adjusted')
      expect(movement.quantity).to eq(42 - count_before)
    end

    # `to_i` reads anything unparseable as zero, and a zero here is not a
    # no-op — it is an instruction to write the whole shelf off.
    it 'refuses a count that is not a whole number instead of zeroing the shelf' do
      count_before = stock_level.count_on_hand

      expect {
        patch :update, params: { id: stock_level.prefixed_id, count_on_hand: 'invalid' }, as: :json
      }.not_to change { stock_level.reload.count_on_hand }.from(count_before)

      expect(response).to have_http_status(:unprocessable_content)
      expect(stock_level.stock_movements.adjusted).to be_empty
    end

    # "Three more" from a client that has not re-read the shelf: the delta is
    # applied to the count under the lock, not to whatever the client saw.
    it 'moves the shelf by an adjustment and records it as the movement' do
      stock_level.set_count_on_hand(10)

      patch :update, params: { id: stock_level.prefixed_id, adjustment: -3, reason: 'damaged' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['count_on_hand']).to eq(7)
      movement = stock_level.stock_movements.adjusted.last
      expect(movement.quantity).to eq(-3)
      # A known code is stored as its English text, so one cause is one string
      # however the admin who recorded it had their dashboard set.
      expect(movement.reason).to eq('Damaged')
    end

    it 'refuses an adjustment that is not a whole number' do
      patch :update, params: { id: stock_level.prefixed_id, adjustment: 'two' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(stock_level.stock_movements.adjusted).to be_empty
    end

    it 'refuses a count and an adjustment in the same request' do
      patch :update, params: { id: stock_level.prefixed_id, count_on_hand: 5, adjustment: 1 }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to include('not both')
      expect(stock_level.stock_movements.adjusted).to be_empty
    end

    # One request, one outcome: a 422 must not leave half of it written.
    it 'leaves the rest of the payload unwritten when the correction is refused' do
      stock_level.update!(backorderable: false)

      expect {
        patch :update, params: { id: stock_level.prefixed_id, backorderable: true, count_on_hand: 'invalid' }, as: :json
      }.not_to change { stock_level.reload.backorderable }.from(false)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'stores an integration\'s own wording as sent' do
      patch :update, params: { id: stock_level.prefixed_id, count_on_hand: 42, reason: 'Damaged in transit' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stock_level.reload.count_on_hand).to eq(42)
      expect(stock_level.stock_movements.adjusted.last.reason).to eq('Damaged in transit')
    end

    it 'refuses a reason longer than 255 characters and writes nothing' do
      stock_level.update!(backorderable: false)

      expect {
        patch :update, params: { id: stock_level.prefixed_id, backorderable: true, count_on_hand: 42, reason: 'a' * 256 },
                       as: :json
      }.not_to change { stock_level.reload.count_on_hand }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']['reason']).to be_present
      expect(stock_level.stock_movements.adjusted).to be_empty
      expect(stock_level.backorderable).to be(false)
    end

    it 'labels an unlabelled correction in English' do
      patch :update, params: { id: stock_level.prefixed_id, count_on_hand: 42 }, as: :json

      expect(stock_level.stock_movements.adjusted.last.reason).to eq('Manual adjustment')
    end

    it 'rejects a negative count' do
      patch :update, params: { id: stock_level.prefixed_id, count_on_hand: -1 }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(stock_level.reload.count_on_hand).not_to eq(-1)
    end

    it 'toggles backorderable' do
      patch :update, params: { id: stock_level.prefixed_id, backorderable: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stock_level.reload.backorderable).to be true
    end

    it 'ignores variant_id and stock_location_id' do
      other_variant = spree_variants(:large_hoodie)
      other_location = create_stock_location(name: 'Location 3')

      patch :update, params: {
        id: stock_level.prefixed_id,
        variant_id: other_variant.prefixed_id,
        stock_location_id: other_location.prefixed_id,
        count_on_hand: 7
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stock_level.reload.variant_id).to eq(variant.id)
      expect(stock_level.stock_location_id).to eq(stock_location.id)
      expect(stock_level.count_on_hand).to eq(7)
    end
  end

  describe 'DELETE #destroy' do
    it 'destroys the stock item' do
      expect { delete :destroy, params: { id: stock_level.prefixed_id }, as: :json }.
        to change(Spree::StockLevel, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'POST #bulk_upsert' do
    # Shadows the file-level rows: the feed scenarios need a location owned by
    # this store and a known starting count, with no leftover levels.
    let!(:stock_location) { create_stock_location(name: 'Location 5', store: store) }

    before do
      variant.stock_levels.destroy_all
      Spree::StockLevel.create!(variant: variant, stock_location: stock_location, count_on_hand: 5)
      variant.stock_levels.reload
    end

    def stock_level
      variant.stock_levels.find_by(stock_location: stock_location)
    end

    it 'sets the level a feed reports' do
      post :bulk_upsert, params: {
        stock_levels: [{ variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id,
                        count_on_hand: 12 }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['stock_level_count']).to eq(1)
      expect(stock_level.count_on_hand).to eq(12)
    end

    # A merchant has to be able to see why a number moved, so a feed writes
    # history rather than overwriting the figure.
    it 'records the change as a movement rather than a silent overwrite' do
      expect do
        post :bulk_upsert, params: {
          stock_levels: [{ variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id,
                          count_on_hand: 12 }]
        }, as: :json
      end.to change(Spree::StockMovement, :count).by(1)

      expect(Spree::StockMovement.last.quantity).to eq(7)
    end

    it 'accepts a relative adjustment as well as an absolute level' do
      post :bulk_upsert, params: {
        stock_levels: [{ variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id,
                        adjustment: -2 }]
      }, as: :json

      expect(stock_level.count_on_hand).to eq(3)
    end

    it 'writes many pairs in one call' do
      second = spree_variants(:large_hoodie)
      second.stock_levels.destroy_all
      Spree::StockLevel.create!(variant: second, stock_location: stock_location, count_on_hand: 0)

      post :bulk_upsert, params: {
        stock_levels: [
          { variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id, count_on_hand: 1 },
          { variant_id: second.prefixed_id, stock_location_id: stock_location.prefixed_id, count_on_hand: 2 }
        ]
      }, as: :json

      expect(json_response['stock_level_count']).to eq(2)
      expect(stock_level.count_on_hand).to eq(1)
      expect(second.stock_levels.find_by(stock_location: stock_location).count_on_hand).to eq(2)
    end

    it 'sets the backorder flag when the feed states it' do
      post :bulk_upsert, params: {
        stock_levels: [{ variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id,
                        count_on_hand: 5, backorderable: false }]
      }, as: :json

      expect(stock_level.backorderable).to be(false)
    end

    it 'rejects a row that names neither a level nor an adjustment' do
      post :bulk_upsert, params: {
        stock_levels: [{ variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']['rows'].first['missing']).to include('count_on_hand')
    end

    it 'refuses a row whose reason is too long, names it, and writes nothing' do
      second = spree_variants(:large_hoodie)
      second.stock_levels.destroy_all
      Spree::StockLevel.create!(variant: second, stock_location: stock_location, count_on_hand: 0)

      expect do
        post :bulk_upsert, params: {
          stock_levels: [
            { variant_id: second.prefixed_id, stock_location_id: stock_location.prefixed_id, count_on_hand: 2 },
            { variant_id: variant.prefixed_id, stock_location_id: stock_location.prefixed_id,
              count_on_hand: 12, reason: 'a' * 256 }
          ]
        }, as: :json
      end.not_to change(Spree::StockMovement, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('invalid_stock_levels')
      row = json_response['error']['details']['rows'].first
      expect(row['index']).to eq(1)
      expect(row['errors']['reason']).to be_present
      expect(stock_level.count_on_hand).to eq(5)
      expect(second.stock_levels.find_by(stock_location: stock_location).count_on_hand).to eq(0)
    end

    it 'refuses to write another store stock' do
      other_store = spree_stores(:other)
      other_location = create_stock_location(name: 'Location 6', store: other_store)

      post :bulk_upsert, params: {
        stock_levels: [{ variant_id: variant.prefixed_id, stock_location_id: other_location.prefixed_id,
                        count_on_hand: 99 }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(stock_level.count_on_hand).to eq(5)
    end

    it 'asks for the parameter rather than silently doing nothing' do
      post :bulk_upsert, params: {}, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('missing_stock_levels')
    end

    it 'accepts an empty batch as a no-op' do
      post :bulk_upsert, params: { stock_levels: [] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['stock_level_count']).to eq(0)
    end
  end
end
