require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PromotionRulesController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:promotion) { create(:promotion, store: store) }

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    it 'creates a rule on a promotion in the current store' do
      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'first_order'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(promotion.reload.promotion_rules.map(&:type)).to include('Spree::Promotion::Rules::FirstOrder')
    end

    it 'creates a channel rule, storing the selected channel IDs in preferences' do
      channel = create(:channel, store: store)

      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'channel',
        preferences: { channel_ids: [channel.prefixed_id] }
      }, as: :json

      expect(response).to have_http_status(:created)
      rule = promotion.reload.promotion_rules.find { |r| r.is_a?(Spree::Promotion::Rules::Channel) }
      expect(rule).to be_present
      expect(rule.preferred_channel_ids.map(&:to_s)).to eq([channel.id.to_s])
    end

    it 'creates a market rule, storing the selected market IDs in preferences' do
      market = create(:market, store: store)

      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'market',
        preferences: { market_ids: [market.prefixed_id] }
      }, as: :json

      expect(response).to have_http_status(:created)
      rule = promotion.reload.promotion_rules.find { |r| r.is_a?(Spree::Promotion::Rules::Market) }
      expect(rule).to be_present
      expect(rule.preferred_market_ids.map(&:to_s)).to eq([market.id.to_s])
    end

    it 'creates a collection rule and renders its collection ids' do
      collection = create(:collection, store: store)

      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'collection',
        collection_ids: [collection.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['collection_ids']).to eq([collection.prefixed_id])
    end

    it 'creates a tag rule, storing the tags and match policy in preferences' do
      post :create, params: {
        promotion_id: promotion.prefixed_id,
        type: 'tag',
        preferences: { tags: ['outlet', ' sale '], match_policy: 'none' }
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['type']).to eq('tag')
      expect(json_response['preferences']).to include('tags' => %w[outlet sale], 'match_policy' => 'none')
    end

    it "404s for a promotion that belongs to another store" do
      foreign_promotion = create(:promotion, store: create(:store))

      post :create, params: {
        promotion_id: foreign_promotion.prefixed_id,
        type: 'first_order'
      }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(foreign_promotion.reload.promotion_rules).to be_empty
    end
  end

  describe 'GET #index' do
    it "404s when listing rules of another store's promotion" do
      foreign_promotion = create(:promotion, store: create(:store))
      create(:promotion_rule_user, promotion: foreign_promotion)

      get :index, params: { promotion_id: foreign_promotion.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
