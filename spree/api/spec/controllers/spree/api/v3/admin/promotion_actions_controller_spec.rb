require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PromotionActionsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, store: store) }

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    it 'creates an action on a promotion in the current store' do
      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'create_adjustment'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(promotion.reload.promotion_actions.map(&:type))
        .to include('Spree::Promotion::Actions::CreateAdjustment')
    end

    it "404s for a promotion that belongs to another store" do
      foreign_promotion = Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-2',
        starts_at: 1.hour.ago,
        store: spree_stores(:other)
      )

      post :create, params: {
        promotion_id: foreign_promotion.prefixed_id,
        type: 'create_adjustment'
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign_promotion.reload.promotion_actions).to be_empty
    end

    it "gifts only the store's own variants" do
      own_variant = spree_products(:shirt).default_variant
      foreign_variant = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: spree_stores(:other)
      ).default_variant

      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'create_line_items',
        line_items: [
          { variant_id: own_variant.prefixed_id, quantity: 1 },
          { variant_id: foreign_variant.prefixed_id, quantity: 1 },
          { variant_id: foreign_variant.id, quantity: 1 }
        ]
      }, as: :json

      expect(response).to have_http_status(:created)
      gifted = promotion.reload.promotion_actions.last.promotion_action_line_items.map(&:variant_id)
      expect(gifted).to eq([own_variant.id])
    end
  end

  describe 'GET #index' do
    it "404s when listing actions of another store's promotion" do
      foreign_promotion = Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-3',
        starts_at: 1.hour.ago,
        store: spree_stores(:other)
      )
      Spree::Promotion::Actions::CreateAdjustment.create!(
        promotion: foreign_promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10)
      )

      get :index, params: { promotion_id: foreign_promotion.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #calculators' do
    it 'returns calculator api types that match the action serializer' do
      get :calculators, params: { type: 'create_adjustment' }, as: :json

      expect(response).to have_http_status(:ok)
      types = json_response['data'].map { |entry| entry['type'] }
      expect(types).to include('flat_rate')
      expect(types).not_to include('Spree::Calculator::FlatRate')
    end
  end
end
