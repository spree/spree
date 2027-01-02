require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Categories::PublicationsController, type: :controller do
  use_record_fixtures

  it_behaves_like 'channel publications endpoint', :category

  describe 'a category under a parent the channel does not show' do
    render_views

    include_context 'API v3 Admin authenticated'

    before { request.headers.merge!(headers) }

    it 'names the parent that hides it' do
      parent = Spree::Category.create!(name: 'Category 1', store: store)
      child = Spree::Category.create!(name: 'Category 2', store: store, parent: parent)
      top_level = Spree::Category.create!(name: 'Category 3', store: store)
      [child, top_level].each { |category| category.publications.create!(channel: store.default_channel) }

      get :index, params: { category_id: child.prefixed_id }, as: :json

      expect(json_response['data'].pluck('hidden_by_ancestor_id')).to eq([parent.prefixed_id])

      get :index, params: { category_id: top_level.prefixed_id }, as: :json

      expect(json_response['data'].pluck('hidden_by_ancestor_id')).to eq([nil])
    end
  end
end
