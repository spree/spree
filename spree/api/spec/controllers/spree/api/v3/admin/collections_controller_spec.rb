require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CollectionsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:collection) do
    Spree::Collection.create!(store: store, name: 'Summer Sale').
      tap { |collection| collection.publications.create!(channel: store.default_channel) }
  end
  let!(:other_store) { spree_stores(:other) }
  let!(:other_collection) { Spree::Collection.create!(name: 'Collection 2', store: other_store) }

  before { request.headers.merge!(headers) }

  def created_collection
    Spree::Collection.find_by_prefix_id(json_response['id'])
  end

  describe 'GET #index' do
    it 'lists collections for the current store only' do
      get :index, params: {}, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |c| c['id'] }
      expect(ids).to include(collection.prefixed_id)
      expect(ids).not_to include(other_collection.prefixed_id)
    end

    it 'returns collections in list order' do
      Spree::Collection.create!(store: store, name: 'Second collection')
      third = Spree::Collection.create!(store: store, name: 'Third collection')
      third.insert_at(1)
      collection.insert_at(2)

      get :index, as: :json

      expect(json_response['data'].pluck('name')).to eq(['Third collection', 'Summer Sale', 'Second collection'])
      expect(json_response['data'].pluck('position')).to eq([1, 2, 3])
    end

    it 'returns collections in list order when filtered by permalink' do
      Spree::Collection.create!(store: store, name: 'Second collection', permalink: 'second-sale')
      third = Spree::Collection.create!(store: store, name: 'Third collection', permalink: 'third-sale')
      third.insert_at(1)
      collection.update!(permalink: 'summer-sale')
      collection.insert_at(2)

      get :index, params: { q: { permalink_cont: 'sale' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('name')).to eq(['Third collection', 'Summer Sale', 'Second collection'])
    end

    it 'exposes the merchandising config + timestamps (admin surface)' do
      get :index, params: {}, as: :json

      data = json_response['data'].find { |c| c['id'] == collection.prefixed_id }
      expect(data).to include('automatic', 'rules_match_policy', 'created_at', 'updated_at')
    end

    # Rules are expand-gated: a listing would otherwise serialize every
    # collection's full rule set for callers that only need the basics.
    it 'omits rules unless expanded' do
      get :index, params: {}, as: :json

      data = json_response['data'].find { |c| c['id'] == collection.prefixed_id }
      expect(data).not_to have_key('rules')
    end
  end

  describe 'GET #show' do
    let!(:automatic) { Spree::Collection.create!(automatic: true, rules_match_policy: 'all', store: store, name: 'On Sale') }
    let!(:rule) { Spree::CollectionRules::Tag.create!(match_policy: 'contains', collection: automatic, value: 'summer') }

    it 'returns the collection with its rules when expanded' do
      get :show, params: { id: automatic.prefixed_id, expand: 'rules' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['automatic']).to be(true)
      rules = json_response['rules']
      expect(rules.length).to eq(1)
      expect(rules.first).to include(
        'type' => 'tag', 'value' => 'summer', 'match_policy' => 'contains'
      )
      expect(rules.first['id']).to start_with('crule_')
    end

    it "returns not found for another store's collection" do
      get :show, params: { id: other_collection.prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates a manual collection owned by the store' do
      post :create, params: { name: 'New Arrivals' }, as: :json

      expect(response).to have_http_status(:created)
      created = created_collection
      expect(created.name).to eq('New Arrivals')
      expect(created.store).to eq(store)
      expect(created.automatic).to be(false)
    end

    it 'creates an automatic collection with typed rules from the flat rules payload' do
      post :create, params: {
        name: 'On Sale',
        automatic: true,
        rules_match_policy: 'any',
        rules: [
          { type: 'tag', value: 'summer', match_policy: 'contains' },
          { type: 'sale', value: 'true', match_policy: 'is_equal_to' }
        ]
      }, as: :json

      expect(response).to have_http_status(:created)
      created = created_collection
      expect(created.automatic).to be(true)
      expect(created.rules.map(&:type)).to match_array(
        %w[Spree::CollectionRules::Tag Spree::CollectionRules::Sale]
      )
    end

    it 'refuses a rule with an unknown type, naming the accepted ones' do
      post :create, params: {
        name: 'On Sale', automatic: true,
        rules: [{ type: 'Spree::CollectionRules::Tag', value: 'summer', match_policy: 'contains' }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']['/rules/0/type'].first).to include('is not a collection rule offered here', 'tag')
      expect(Spree::Collection.where(name: 'On Sale')).not_to exist
    end

    it 'returns 422 for a blank name' do
      post :create, params: { name: '' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    context 'publishing' do
      let!(:online) { store.default_channel }
      let!(:pos) { Spree::Channel.create!(code: 'channel-1', store: store, name: 'POS') }
      let!(:retired) { Spree::Channel.create!(code: 'channel-2', store: store, name: 'Retired', active: false) }

      it 'publishes on every active channel of the store when no publications are sent' do
        post :create, params: { name: 'New Arrivals' }, as: :json

        expect(response).to have_http_status(:created)
        expect(created_collection.publications.map(&:channel)).to match_array(store.channels.active.to_a)
        expect(created_collection.publications.map(&:channel)).not_to include(retired)
      end

      it 'publishes only on the channels sent' do
        post :create, params: { name: 'POS Only', publications: [{ channel_id: pos.prefixed_id }] }, as: :json

        expect(response).to have_http_status(:created)
        expect(created_collection.publications.map(&:channel)).to eq([pos])
      end

      it 'ignores the deprecated automatic flag' do
        post :create, params: { name: 'Flagged', automatic: true }, as: :json

        expect(response).to have_http_status(:created)
        expect(created_collection.automatic).to be(false)
      end
    end

    context 'rule types' do
      let(:category) { Spree::Category.create!(name: 'Category 1', store: store) }

      it 'stores a record-backed rule value from its prefixed id and renders it back' do
        post :create, params: {
          name: 'Shoes', expand: 'rules',
          rules: [{ type: 'category', value: category.prefixed_id, match_policy: 'is_equal_to',
                    preferences: { include_descendants: true } }]
        }, as: :json

        expect(response).to have_http_status(:created)
        rule = created_collection.rules.first
        expect(rule.value).to eq(category.id.to_s)
        expect(rule.preferred_include_descendants).to be(true)
        expect(json_response['rules'].first).to include('value' => category.prefixed_id)
      end

      it 'accepts a currency on a price rule' do
        post :create, params: {
          name: 'Under 50', expand: 'rules',
          rules: [{ type: 'price', value: '50', match_policy: 'less_than', preferences: { currency: 'USD' } }]
        }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['rules'].first).to include('preferences' => { 'currency' => 'USD' }, 'match_policy' => 'less_than')
      end

      it 'refuses a relation the rule type does not accept' do
        post :create, params: {
          name: 'Bad Title', rules: [{ type: 'title', value: 'shirt', match_policy: 'greater_than' }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(Spree::Collection.where(name: 'Bad Title')).not_to exist
      end

      it "refuses another store's category" do
        foreign = Spree::Category.create!(name: 'Category 2', store: other_store)

        post :create, params: {
          name: 'Foreign', rules: [{ type: 'category', value: foreign.prefixed_id, match_policy: 'is_equal_to' }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates collection attributes' do
      patch :update, params: { id: collection.prefixed_id, name: 'Winter Sale' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(collection.reload.name).to eq('Winter Sale')
    end

    context 'publications' do
      let!(:pos) { Spree::Channel.create!(store: store, name: 'POS', code: 'pos') }

      it 'changes no publication when the collection does not save' do
        patch :update, params: { id: collection.prefixed_id, name: '', publications: [] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(collection.reload.channels).to include(store.default_channel)
      end

      it 'returns not found for a channel the store does not have, and unpublishes nothing' do
        patch :update, params: { id: collection.prefixed_id, publications: [{ channel_id: 'ch_doesnotexist' }] }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(collection.reload.channels).to include(store.default_channel)
      end

      it 'reports an invalid window on the publication' do
        patch :update, params: {
          id: collection.prefixed_id,
          publications: [{ channel_id: pos.prefixed_id, published_at: 2.days.from_now.iso8601, unpublished_at: 1.day.from_now.iso8601 }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details').keys).to include('publications.unpublished_at')
        expect(collection.reload.channels).not_to include(pos)
      end
    end

    it 'queues the regeneration a rule change needs rather than running it in the request' do
      expect do
        patch :update, params: { id: collection.prefixed_id, rules: [{ type: 'tag', value: 'sale', match_policy: 'is_equal_to' }] }, as: :json
      end.to have_enqueued_job(Spree::Collections::RegenerateProductsJob).with(collection.id).once

      expect(response).to have_http_status(:ok)
      expect(collection.reload).to be_automatic
    end

    # The full desired rule set is sent under `rules`: present ids update,
    # id-less entries create, omitted rules are destroyed (sync setter).
    context 'rules sync' do
      let!(:automatic) do
        Spree::Collection.create!(
          name: 'Automatic Collection 2',
          automatic: true,
          rules_match_policy: 'all',
          store: store
        )
      end
      let!(:keep) { Spree::CollectionRules::Tag.create!(match_policy: 'contains', collection: automatic, value: 'keep') }
      let!(:drop) { Spree::CollectionRules::Tag.create!(match_policy: 'contains', collection: automatic, value: 'drop') }

      it 'updates present rules, creates new ones, and destroys omitted ones' do
        patch :update, params: {
          id: automatic.prefixed_id,
          rules: [
            { id: keep.prefixed_id, value: 'kept' },
            { type: 'sale', value: 'true', match_policy: 'is_equal_to' }
          ]
        }, as: :json

        expect(response).to have_http_status(:ok)
        automatic.reload
        expect(automatic.rules.count).to eq(2)
        expect(automatic.rules.find_by(id: keep.id).value).to eq('kept')
        expect(Spree::CollectionRule.find_by(id: drop.id)).to be_nil
        expect(automatic.rules.map(&:type)).to include('Spree::CollectionRules::Sale')
      end

      # `/collection_rules/types` advertises the shorthand (`tag`), which is
      # the only spelling writes accept.
      it 'accepts the api_type shorthand for a rule type' do
        patch :update, params: {
          id: automatic.prefixed_id,
          rules: [{ type: 'tag', value: 'summer', match_policy: 'contains' }]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(automatic.reload.rules.map(&:type)).to eq(['Spree::CollectionRules::Tag'])
      end

      # An unregistered class name must never reach the STI `type` column.
      it 'rejects a rule type that is not registered' do
        patch :update, params: {
          id: automatic.prefixed_id,
          rules: [{ type: 'Spree::Store', value: 'x', match_policy: 'is_equal_to' }]
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(automatic.reload.rules.map(&:type)).not_to include('Spree::Store')
      end
    end
  end

  describe 'publications' do
    let!(:pos) { Spree::Channel.create!(code: 'channel-4', store: store, name: 'POS') }

    it 'replaces the set on update' do
      patch :update, params: {
        id: collection.prefixed_id,
        publications: [{ channel_id: pos.prefixed_id, published_at: 1.day.from_now.iso8601 }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(collection.publications.reload.map(&:channel)).to eq([pos])
      expect(collection.publications.first.published_at).to be_present
    end

    it 'renders publications when expanded' do
      get :show, params: { id: collection.prefixed_id, expand: 'publications' }, as: :json

      expect(json_response['publications'].pluck('channel_id')).
        to include(store.default_channel.prefixed_id)
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes the collection' do
      delete :destroy, params: { id: collection.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Collection.find_by_prefix_id(collection.prefixed_id)).to be_nil
    end
  end

  # Flat acts_as_list: the collection's own order is reordered by sending
  # `position` on update (no dedicated reposition action) — acts_as_list shuffles
  # siblings on save.
  describe 'reordering via position on update' do
    let!(:c1) { Spree::Collection.create!(name: 'Collection 7', store: store) }
    let!(:c2) { Spree::Collection.create!(name: 'Collection 8', store: store) }
    let!(:c3) { Spree::Collection.create!(name: 'Collection 9', store: store) }

    def ordered_trio
      trio = [c1.id, c2.id, c3.id]
      store.collections.reorder(:position).pluck(:id).select { |id| trio.include?(id) }
    end

    it 'moves a collection above its siblings when position is sent' do
      patch :update, params: { id: c3.prefixed_id, position: c1.reload.position }, as: :json

      expect(response).to have_http_status(:ok)
      expect(ordered_trio).to eq([c3.id, c1.id, c2.id])
    end
  end
end
