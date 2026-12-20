require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Categories::PublicationsController, type: :controller do
  it_behaves_like 'channel publications endpoint', :category

  describe 'a category under a parent the channel does not show' do
    render_views

    include_context 'API v3 Admin authenticated'

    before { request.headers.merge!(headers) }

    it 'names the parent that hides it' do
      parent = create(:category, :unpublished, store: store)
      child = create(:category, store: store, parent: parent)

      get :index, params: { category_id: child.prefixed_id }, as: :json

      expect(json_response['data'].pluck('hidden_by_ancestor_id')).to eq([parent.prefixed_id, parent.prefixed_id])

      get :index, params: { category_id: create(:category, store: store).prefixed_id }, as: :json

      expect(json_response['data'].pluck('hidden_by_ancestor_id')).to eq([nil, nil])
    end
  end
end
