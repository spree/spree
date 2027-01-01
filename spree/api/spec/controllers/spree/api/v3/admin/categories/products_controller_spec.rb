require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Categories::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:category) { Spree::Category.create!(name: 'Clothing', store: store) }

  before { request.headers.merge!(headers) }

  def classified_ids
    Spree::ProductCategory.where(category_id: category.id).order(:position).pluck(:product_id)
  end

  describe 'GET #index' do
    let!(:product_a) { spree_products(:shirt) }
    let!(:product_b) { spree_products(:cap) }
    let!(:product_c) { spree_products(:belt) }
    let!(:other_category_product) { spree_products(:scarf) }
    let!(:other_category) { Spree::Category.create!(name: 'Other', store: store) }

    before do
      Spree::ProductCategory.create!(category: category, product: product_b, position: 1)
      Spree::ProductCategory.create!(category: category, product: product_a, position: 2)
      Spree::ProductCategory.create!(category: category, product: product_c, position: 3)
      # A product in a different category must not leak into this list.
      Spree::ProductCategory.create!(category: other_category, product: other_category_product, position: 1)
    end

    # The filter joins product categories too; it used to share this
    # endpoint's join, so one row had to be in both categories.
    it 'filters by a sibling category' do
      sibling = Spree::Category.create!(name: 'Sibling', store: store)
      Spree::ProductCategory.create!(category: sibling, product: product_a, position: 1)

      get :index, params: { category_id: category.prefixed_id, q: { in_categories: [sibling.prefixed_id] } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([product_a.prefixed_id])
    end

    it 'lists only the category products, ordered by classification position' do
      get :index, params: { category_id: category.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      ids = json_response['data'].map { |p| p['id'] }
      # Ordered by position (b, a, c) — a DISTINCT/ORDER-BY mismatch on Postgres
      # would 500 here, so this exercises the ordered, deduplicated collection.
      expect(ids).to eq([product_b.prefixed_id, product_a.prefixed_id, product_c.prefixed_id])
      expect(ids).not_to include(other_category_product.prefixed_id)
    end

    # This list turns DISTINCT off, so a filter that repeats products shows here.
    it 'lists a product stocked in several locations once when filtered to in stock' do
      Spree::StockLevel.update_all(count_on_hand: 0, backorderable: false)
      %w[First Second].each do |name|
        product_a.default_variant.stock_levels.create!(stock_location: create_stock_location(name: name, store: store), count_on_hand: 5)
      end

      get :index, params: { category_id: category.prefixed_id, q: { in_stock: '1' } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([product_a.prefixed_id])
      expect(json_response['meta']['count']).to eq(1)
    end

    it 'sorts by price a list filtered by price' do
      product_a.default_variant.set_price('USD', 30)
      product_b.default_variant.set_price('USD', 20)
      product_c.default_variant.set_price('USD', 5)

      get :index, params: { category_id: category.prefixed_id, q: { price_gte: '10' }, sort: '-price' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([product_a.prefixed_id, product_b.prefixed_id])
    end

    it 'sorts by price and then name a list filtered by price' do
      product_a.update!(name: 'Zebra')
      product_b.update!(name: 'Apple')
      product_c.update!(name: 'Mango')
      [product_a, product_b].each { |product| product.default_variant.set_price('USD', 20) }
      product_c.default_variant.set_price('USD', 30)

      get :index, params: { category_id: category.prefixed_id, q: { price_gte: '10' }, sort: '-price,name' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to eq([product_c, product_b, product_a].map(&:prefixed_id))
    end

    it 'returns an empty list for a category with no products' do
      empty = Spree::Category.create!(name: 'Empty', store: store)
      get :index, params: { category_id: empty.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to eq([])
    end
  end

  it_behaves_like 'a product membership surface' do
    let(:parent_route_params) { { category_id: category.prefixed_id } }
    let(:foreign_parent_route_params) do
      { category_id: Spree::Category.create!(name: 'Category 4', store: spree_stores(:other)).prefixed_id }
    end

    def seed_member(product)
      Spree::Categories::AddProducts.call(categories: [category], products: [product])
    end

    def member_products
      category.products.reload.to_a
    end
  end

  describe 'PATCH #reposition' do
    let!(:first)  { spree_products(:shirt) }
    let!(:second) { spree_products(:cap) }
    let!(:third)  { spree_products(:belt) }

    before do
      Spree::ProductCategory.create!(category: category, product: first, position: 1)
      Spree::ProductCategory.create!(category: category, product: second, position: 2)
      Spree::ProductCategory.create!(category: category, product: third, position: 3)
    end

    it 'moves a product to the requested index' do
      patch :reposition, params: { category_id: category.prefixed_id, id: third.prefixed_id, new_position: 0 }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(classified_ids).to eq([third.id, first.id, second.id])
    end

    it 'returns 422 for a missing new_position' do
      patch :reposition, params: { category_id: category.prefixed_id, id: third.prefixed_id }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'returns 422 for a non-integer new_position' do
      patch :reposition, params: { category_id: category.prefixed_id, id: third.prefixed_id, new_position: 'abc' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
