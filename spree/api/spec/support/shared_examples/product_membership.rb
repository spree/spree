# The battery every host of Spree::Api::V3::Admin::ProductMembership runs —
# categories, collections, catalogs and price lists expose the same uniform
# nested products surface, so its contract is asserted once, against each.
#
# A host spec provides:
#   parent_route_params         — route params naming the parent (e.g. { catalog_id: … })
#   foreign_parent_route_params — the same shape naming another store's parent
#   seed_member(product)        — makes the product a member outside the endpoint
#   member_products             — the parent's current member products, freshly read
RSpec.shared_examples 'a product membership surface' do
  describe 'GET #index' do
    it 'lists the members' do
      member = spree_products(:shirt)
      seed_member(member)

      get :index, params: parent_route_params, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |row| row['id'] }).to include(member.prefixed_id)
    end

    it 'lists a member stocked in several places once when filtered to in stock' do
      member = store.products.create!(name: 'Stocked twice', status: 'active')
      [member.default_variant, member.variants.create!(sku: 'STOCKED-TWICE-2')].each_with_index do |variant, index|
        location = store.stock_locations.create!(name: "Warehouse #{index}", propagate_all_variants: false)
        variant.stock_levels.create!(stock_location: location, count_on_hand: 5)
      end
      seed_member(member)

      get :index, params: parent_route_params.merge(q: { in_stock: '1' }), as: :json

      expect(json_response['data'].pluck('id')).to eq([member.prefixed_id])
      expect(json_response['meta']['count']).to eq(1)
    end

    it '404s under another store parent' do
      get :index, params: foreign_parent_route_params, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'adds store products in bulk by prefixed id' do
      products = [spree_products(:shirt), spree_products(:cap)]

      post :create,
           params: parent_route_params.merge(product_ids: products.map(&:prefixed_id)),
           as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['added_count']).to eq(2)
      expect(member_products).to match_array(products)
    end

    it 'skips ids that are already members' do
      existing = spree_products(:shirt)
      seed_member(existing)
      fresh = spree_products(:cap)

      post :create,
           params: parent_route_params.merge(product_ids: [existing, fresh].map(&:prefixed_id)),
           as: :json

      expect(json_response['added_count']).to eq(1)
      expect(member_products).to match_array([existing, fresh])
    end

    # The pre-check can go stale under concurrency, so the count is read back
    # from membership rather than from the request's own intent.
    it 'counts what the write actually added, not what was requested' do
      already = spree_products(:shirt)
      seed_member(already)

      post :create,
           params: parent_route_params.merge(product_ids: [already.prefixed_id]),
           as: :json

      expect(json_response['added_count']).to eq(0)
      expect(member_products).to contain_exactly(already)
    end

    it 'silently drops products of another store' do
      foreign = create_product(name: 'Product 1', sku: 'PRODUCT-1', store: spree_stores(:other))

      post :create,
           params: parent_route_params.merge(product_ids: [foreign.prefixed_id]),
           as: :json

      expect(json_response['added_count']).to eq(0)
      expect(member_products).to be_empty
    end
  end

  describe 'DELETE #destroy' do
    it 'removes several products in one request' do
      members = [spree_products(:shirt), spree_products(:cap)]
      members.each { |product| seed_member(product) }

      delete :destroy,
             params: parent_route_params.merge(product_ids: members.map(&:prefixed_id)),
             as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['removed_count']).to eq(2)
      expect(member_products).to be_empty
    end

    it 'ignores ids that are not members' do
      member = spree_products(:shirt)
      seed_member(member)
      outsider = spree_products(:cap)

      delete :destroy,
             params: parent_route_params.merge(product_ids: [member, outsider].map(&:prefixed_id)),
             as: :json

      expect(json_response['removed_count']).to eq(1)
      expect(member_products).to be_empty
    end
  end
end
