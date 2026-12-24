require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CommissionRatesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:rate) { Spree::CommissionRate.create!(kind: 'percentage', store: store, name: 'Standard', value: 10) }
  let(:seller) { spree_sellers(:newcomer) }

  def target_seller
    Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the store rates with their targeting' do
      target_seller

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('crate_')
      expect(row['name']).to eq('Standard')
      expect(row['kind']).to eq('percentage')
      # The rule is identified by `type` alone — the dashboard names it from
      # its own locale files rather than from a server-resolved label.
      rule_payload = row['rules'].first
      expect(rule_payload).to include('type' => 'seller_rule')
      expect(rule_payload).not_to have_key('label')
      expect(rule_payload['seller_ids']).to eq([seller.prefixed_id])
      expect(rule_payload['sellers'].first['id']).to eq(seller.prefixed_id)
    end

    # A seller rule embeds whole seller records, which `read_sellers` guards.
    context 'with a key that reads commissions but not sellers' do
      let(:commissions_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_commissions']
        )
      end
      let(:headers) { { 'x-spree-api-key' => commissions_key.plaintext_token } }

      it 'names the sellers a rule targets without embedding them' do
        target_seller

        get :index, as: :json

        expect(response).to have_http_status(:ok)
        rule_payload = json_response['data'].first['rules'].first
        expect(rule_payload['seller_ids']).to eq([seller.prefixed_id])
        expect(rule_payload).not_to have_key('sellers')
      end
    end

    it 'returns rates in precedence order' do
      Spree::CommissionRate.create!(kind: 'percentage', value: 10, store: store, name: 'Second')
      third = Spree::CommissionRate.create!(kind: 'percentage', value: 10, store: store, name: 'Third')
      third.insert_at(1)
      rate.insert_at(2)

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('name')).to eq(['Third', 'Standard', 'Second'])
      expect(json_response['data'].pluck('position')).to eq([1, 2, 3])
    end

    it "hides another marketplace's rates" do
      other = Spree::CommissionRate.create!(name: 'Commission rate 4', kind: 'percentage', value: 10, store: spree_stores(:other))

      get :index, as: :json

      expect(json_response['data'].map { |row| row['id'] }).not_to include(other.prefixed_id)
    end
  end

  describe 'GET #show' do
    it 'refuses a rate belonging to another store' do
      other = Spree::CommissionRate.create!(name: 'Commission rate 5', kind: 'percentage', value: 10, store: spree_stores(:other))

      get :show, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates a rate with its targeting in one request' do
      post :create, params: {
        name: 'Audio sellers',
        kind: 'percentage',
        value: '12.5',
        rules: [{ type: 'seller_rule', preferences: { seller_ids: [seller.prefixed_id] } }]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['value']).to eq('12.5')
      rule_payload = json_response['rules'].first
      expect(rule_payload['type']).to eq('seller_rule')
      expect(rule_payload['seller_ids']).to eq([seller.prefixed_id])
    end

    it 'refuses a fixed rate that states no amount anywhere' do
      post :create, params: { name: 'Flat', kind: 'fixed', value: '2' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'names the unknown rule type in the code and its value, not just the sentence' do
      post :create, params: {
        name: 'Bad rule', kind: 'percentage', value: '10',
        rules: [{ type: 'wishlist_rule', preferences: {} }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      # The dashboard picks its copy from `code`, and needs `type` to name the
      # kind the operator sent — a generic `invalid` would tell it neither.
      expect(json_response['error']['details']['rules'].first).to include(
        'code' => 'invalid_commission_rule_type',
        'type' => 'wishlist_rule'
      )
    end

    it 'refuses a percentage above one hundred' do
      post :create, params: { name: 'Too high', kind: 'percentage', value: '150' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
    end

    it 'writes a floor and a cap per currency' do
      post :create, params: {
        name: 'Bounded', kind: 'percentage', value: '10',
        bounds: { 'USD' => { min_amount: '2', max_amount: '20' }, 'PLN' => { max_amount: '80' } }
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['bounds']).to eq(
        'USD' => { 'min_amount' => '2.00', 'max_amount' => '20.00' },
        'PLN' => { 'min_amount' => nil, 'max_amount' => '80.00' }
      )
    end
  end

  describe 'PATCH #update' do
    it 'replaces the targeting wholesale' do
      target_seller
      category = Spree::Category.create!(name: 'Category 1', store: store)

      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'category_rule', preferences: { category_ids: [category.prefixed_id] } }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(rate.reload.commission_rules.map(&:class)).to eq([Spree::CommissionRules::CategoryRule])
      expect(json_response['rules'].first['category_ids']).to eq([category.prefixed_id])
    end

    # A rule can only name records of its own marketplace. The preference
    # writer checks as it writes, so the caller is told which id was wrong
    # rather than having it silently dropped — and the rate keeps the targeting
    # it had, since a half-applied payload could widen what it charges.
    it 'refuses a rule naming another store record, leaving the targeting alone' do
      target_seller
      foreign_seller = Spree::Seller.create!(name: 'Seller 1', store: spree_stores(:other))

      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'seller_rule', preferences: { seller_ids: [foreign_seller.prefixed_id] } }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('invalid_preferences')
      expect(json_response['error']['details']).to have_key('/rules/0/preferences/seller_ids')
      expect(rate.reload.commission_rules.map(&:class)).to eq([Spree::CommissionRules::SellerRule])
    end

    it 'refuses a rule kind nobody registered' do
      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'nonsense_rule', preferences: {} }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'refuses a rule naming a record that no longer exists' do
      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'seller_rule', preferences: { seller_ids: ['sel_gone'] } }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('invalid_preferences')
    end

    it 'still accepts an empty list as clearing the targeting' do
      target_seller

      patch :update, params: { id: rate.prefixed_id, rules: [] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(rate.reload.commission_rules).to be_empty
    end

    # Products are named with the prefixed ids every client sends, and are
    # kept in a table rather than the preferences blob — so unlike the other
    # reference lists they are resolved by the controller.
    it 'links products by their prefixed ids' do
      product = spree_products(:shirt)

      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'product_rule', product_ids: [product.prefixed_id] }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(rate.reload.commission_rules.first.products).to eq([product])
    end

    # A rate narrowed to another marketplace's catalog would also read those
    # products' ids straight back through the serializer.
    it 'drops a product this store cannot reach' do
      foreign_product = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      )

      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'product_rule', product_ids: [foreign_product.id] }]
      }, as: :json

      expect(rate.reload.commission_rules.first.products).to be_empty
    end

    # The rule kind that could not exist while a rule could only name a record.
    it 'accepts a value band' do
      patch :update, params: {
        id: rate.prefixed_id,
        rules: [{ type: 'item_total_rule', preferences: { min_amount: '50', max_amount: '200' } }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      band = rate.reload.commission_rules.first
      expect(band).to be_a(Spree::CommissionRules::ItemTotalRule)
      expect(band.preferred_min_amount).to eq(50)
    end
  end

  describe 'reordering' do
    # The list is the precedence, so moving a row is how an operator changes
    # which rate wins.
    it 'moves a rate through the list' do
      top = Spree::CommissionRate.create!(name: 'Commission rate 6', kind: 'percentage', value: 10, store: store)

      patch :update, params: { id: rate.prefixed_id, position: 1 }, as: :json

      expect(response).to have_http_status(:ok)
      expect(store.commission_rates.ordered.to_a).to eq([rate, top])
    end
  end

  describe 'DELETE #destroy' do
    it 'removes a rate' do
      delete :destroy, params: { id: rate.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::CommissionRate.where(id: rate.id)).to be_empty
    end
  end

  describe 'GET #rule_types' do
    it 'describes every registered rule kind, so a client builds its own editor' do
      get :rule_types, as: :json

      expect(response).to have_http_status(:ok)
      types = json_response['data']
      expect(types.map { |row| row['type'] }).
        to include('seller_rule', 'category_rule', 'product_rule', 'item_total_rule')

      band = types.find { |row| row['type'] == 'item_total_rule' }
      expect(band['name']).to eq('Sale value')
      expect(band['schema']['properties'].keys).to include('min_amount', 'max_amount')

      products = types.find { |row| row['type'] == 'product_rule' }
      expect(products['association_fields']).to include('product_ids')

      sellers = types.find { |row| row['type'] == 'seller_rule' }
      expect(sellers['association_fields']).to include('seller_ids')

      categories = types.find { |row| row['type'] == 'category_rule' }
      expect(categories['association_fields']).to include('category_ids')
    end
  end
end
