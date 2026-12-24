require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PromotionRulesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, store: store) }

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
      channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store)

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
      market = Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        name: 'Market 1',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )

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
      collection = Spree::Collection.create!(name: 'Collection 1', store: store)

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
      foreign_promotion = Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-2',
        starts_at: 1.hour.ago,
        store: spree_stores(:other)
      )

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
      foreign_promotion = Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-3',
        starts_at: 1.hour.ago,
        store: spree_stores(:other)
      )
      Spree::Promotion::Rules::User.create!(promotion: foreign_promotion)

      get :index, params: { promotion_id: foreign_promotion.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
