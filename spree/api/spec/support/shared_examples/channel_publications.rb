# The nested `publications` endpoint of a category or collection
# (Spree::Api::V3::Admin::ChannelPublications).
RSpec.shared_examples 'channel publications endpoint' do |resource|
  let(:record_class) { "Spree::#{resource.to_s.camelize}".constantize }
  let(:parent_key) { :"#{resource}_id" }

  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:record) { record_class.create!(name: 'Summer', store: store) }
  let!(:pos) { Spree::Channel.create!(code: 'channel-1', store: store, name: 'POS') }
  let(:other_store) { spree_stores(:other) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    let!(:publication) { record.publications.create!(channel: store.default_channel) }

    it "lists the record's publications" do
      get :index, params: { parent_key => record.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([publication.prefixed_id])
      expect(json_response['data'].first).to include('channel_id' => store.default_channel.prefixed_id,
                                                     parent_key.to_s => record.prefixed_id)
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { parent_key => record.prefixed_id }, as: :json }

      let!(:more_publications) do
        Array.new(2) do
          channel = Spree::Channel.create!(name: "Channel #{SecureRandom.hex(3)}", code: "channel-#{SecureRandom.hex(3)}", store: store)
          record.publications.create!(channel: channel)
        end
      end
    end

    it "returns not found for another store's record" do
      foreign = record_class.create!(name: 'Winter', store: other_store, channels: [other_store.default_channel])

      get :index, params: { parent_key => foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'publishes the record on a channel with a window' do
      published_at = 1.day.from_now.change(usec: 0)

      post :create, params: { parent_key => record.prefixed_id, channel_id: pos.prefixed_id,
                              published_at: published_at.iso8601 }, as: :json

      expect(response).to have_http_status(:created)
      publication = record.publications.reload.first
      expect(publication.channel).to eq(pos)
      expect(publication.published_at).to eq(published_at)
    end

    it "returns not found for another store's channel" do
      foreign_channel = Spree::Channel.create!(name: 'Channel 3', code: 'channel-3', store: other_store)

      post :create, params: { parent_key => record.prefixed_id, channel_id: foreign_channel.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(record.publications.reload).to be_empty
    end

    it 'refuses a window that ends before it starts' do
      post :create, params: { parent_key => record.prefixed_id, channel_id: pos.prefixed_id,
                              published_at: 2.days.from_now.iso8601, unpublished_at: 1.day.from_now.iso8601 }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'refuses a second publication on the same channel' do
      record.publications.create!(channel: pos)

      post :create, params: { parent_key => record.prefixed_id, channel_id: pos.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    let!(:publication) { record.publications.create!(channel: pos) }

    it 'changes the window and keeps the channel' do
      unpublished_at = 3.days.from_now.change(usec: 0)

      patch :update, params: { parent_key => record.prefixed_id, id: publication.prefixed_id,
                               unpublished_at: unpublished_at.iso8601, channel_id: store.default_channel.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(publication.reload.unpublished_at).to eq(unpublished_at)
      expect(publication.channel).to eq(pos)
    end
  end

  describe 'DELETE #destroy' do
    let!(:publication) { record.publications.create!(channel: pos) }

    it 'unpublishes the record from the channel' do
      delete :destroy, params: { parent_key => record.prefixed_id, id: publication.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(record.publications.reload).to be_empty
    end
  end
end
