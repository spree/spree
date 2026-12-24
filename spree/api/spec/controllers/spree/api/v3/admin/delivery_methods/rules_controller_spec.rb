require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::DeliveryMethods::RulesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:delivery_method) do
    Spree::DeliveryMethod.create!(
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
      name: 'Standard'
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:rule) do
      Spree::DeliveryMethodRules::ItemTotalRule.create!(
        delivery_method: delivery_method, preferred_minimum_amount: 25
      )
    end

    it 'lists the method rules with schema-driven config' do
      get :index, params: { delivery_method_id: delivery_method.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['type']).to eq('item_total_rule')
      expect(row['active']).to be(true)
      expect(row['preferences']).to eq('minimum_amount' => '25', 'maximum_amount' => nil)
      expect(row).not_to have_key('preference_schema')
    end
  end

  describe 'POST #create' do
    it 'creates a rule from the wire shorthand' do
      post :create, params: {
        delivery_method_id: delivery_method.prefixed_id,
        type: 'weight_rule',
        preferences: { maximum_weight: '30' }
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['type']).to eq('weight_rule')
      expect(delivery_method.delivery_method_rules.sole.preferred_maximum_weight).to eq(30)
    end

    it 'rejects unregistered types' do
      post :create, params: { delivery_method_id: delivery_method.prefixed_id, type: 'bogus_rule' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'rejects a duplicate rule kind' do
      Spree::DeliveryMethodRules::WeightRule.create!(delivery_method: delivery_method)

      post :create, params: { delivery_method_id: delivery_method.prefixed_id, type: 'weight_rule' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'creates an excluded-products rule from prefixed product ids' do
      product = spree_products(:shirt)

      post :create, params: {
        delivery_method_id: delivery_method.prefixed_id,
        type: 'excluded_products_rule',
        product_ids: [product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['type']).to eq('excluded_products_rule')
      expect(json_response['product_ids']).to eq([product.prefixed_id])
      expect(delivery_method.delivery_method_rules.sole.products).to eq([product])
    end

    # Unreachable ids are dropped rather than failing the save — they cannot
    # become an exclusion either way.
    it 'drops products belonging to another store' do
      other_store_product = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      )

      post :create, params: {
        delivery_method_id: delivery_method.prefixed_id,
        type: 'excluded_products_rule',
        product_ids: [other_store_product.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(delivery_method.delivery_method_rules.sole.products).to be_empty
    end
  end

  describe 'PATCH #update' do
    let!(:rule) { Spree::DeliveryMethodRules::ItemTotalRule.create!(delivery_method: delivery_method) }

    it 'updates preferences and active flag' do
      patch :update, params: {
        delivery_method_id: delivery_method.prefixed_id,
        id: rule.prefixed_id,
        active: false,
        preferences: { minimum_amount: '50' }
      }, as: :json

      expect(response).to have_http_status(:ok)
      rule.reload
      expect(rule.active).to be(false)
      expect(rule.preferred_minimum_amount).to eq(50)
    end

    it 'replaces the excluded products' do
      kept = spree_products(:shirt)
      dropped = spree_products(:cap)
      excluded_rule = Spree::DeliveryMethodRules::ExcludedProductsRule.create!(
        delivery_method: delivery_method, products: [dropped]
      )

      patch :update, params: {
        delivery_method_id: delivery_method.prefixed_id,
        id: excluded_rule.prefixed_id,
        product_ids: [kept.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['product_ids']).to eq([kept.prefixed_id])
      expect(excluded_rule.reload.products).to eq([kept])
    end
  end

  describe 'DELETE #destroy' do
    let!(:rule) { Spree::DeliveryMethodRules::ItemTotalRule.create!(delivery_method: delivery_method) }

    it 'removes the rule' do
      delete :destroy, params: { delivery_method_id: delivery_method.prefixed_id, id: rule.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(delivery_method.delivery_method_rules.count).to eq(0)
    end
  end
end
