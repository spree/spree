require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CatalogsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:catalog) { Spree::Catalog.create!(active: true, store: store, name: 'Wholesale') }

  before { request.headers.merge!(headers) }

  # Standing up an agreement is one request — the catalog and the list it
  # prices through (docs/plans/6.0-catalog-agreement-rework.md).
  it 'writes and returns the description' do
    patch :update, params: { id: catalog.prefixed_id, description: 'Negotiated 2026 terms' }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['description']).to eq('Negotiated 2026 terms')
    expect(catalog.reload.description).to eq('Negotiated 2026 terms')
  end

  describe 'the inline price_list payload' do
    it 'creates the catalog and its owned list together' do
      post :create,
           params: {
             name: 'Wholesale tier',
             price_list: { price_adjustment_percentage: '-15.0' }
           },
           as: :json

      expect(response).to have_http_status(:created)

      created = store.catalogs.find_by(name: 'Wholesale tier')
      list = created.price_list
      expect(list).to be_present
      expect(list.price_adjustment_percentage).to eq(-15)
      # Named after the catalog, since a merchant never sees it separately.
      expect(list.name).to eq('Wholesale tier')
      # Born active: the catalog's own flag already gates the agreement.
      expect(list).to be_active
    end

    # A percentage plus a volume rule is an automatic volume discount, and
    # both halves have to be settable in the one request that stands the
    # agreement up (docs/plans/6.0-price-list-automatic-pricing.md).
    it "ignores another store's variant in the inline prices" do
      foreign_variant = spree_products(:elsewhere).default_variant
      own_variant = spree_products(:shirt).default_variant

      post :create,
           params: {
             name: 'Contract',
             price_list: {
               prices: [
                 { variant_id: foreign_variant.prefixed_id, currency: 'USD', amount: '0.01' },
                 { variant_id: own_variant.prefixed_id, currency: 'USD', amount: '5.00' }
               ]
             }
           },
           as: :json

      expect(response).to have_http_status(:created)
      list = store.catalogs.find_by(name: 'Contract').price_list
      expect(list.prices.where(variant_id: foreign_variant.id)).to be_empty
      expect(list.prices.find_by(variant_id: own_variant.id).amount).to eq(5)
    end

    it 'accepts the contextual rules that make automatic volume pricing work' do
      post :create,
           params: {
             name: 'Bulk tier',
             price_list: {
               price_adjustment_percentage: '-10',
               rules: [{ type: 'volume_rule', preferences: { min_quantity: 10 } }]
             }
           },
           as: :json

      expect(response).to have_http_status(:created)

      list = store.catalogs.find_by(name: 'Bulk tier').price_list
      rule = list.price_rules.sole
      expect(rule).to be_a(Spree::PriceRules::VolumeRule)
      expect(rule.preferred_min_quantity).to eq(10)
    end

    # Switching to hand-entered prices has to take the threshold with it.
    # A rule left behind would gate the merchant's own amounts, and the card
    # stops showing the field, so nothing would explain the missing discount.
    it 'clears the volume rule when the agreement moves to fixed prices' do
      post :create,
           params: {
             name: 'Switcher',
             price_list: {
               price_adjustment_percentage: '-10',
               rules: [{ type: 'volume_rule', preferences: { min_quantity: 10 } }]
             }
           },
           as: :json
      created = store.catalogs.find_by(name: 'Switcher')
      expect(created.price_list.price_rules.count).to eq(1)

      patch :update,
            params: { id: created.prefixed_id,
                      price_list: { price_adjustment_percentage: nil, rules: [] } },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(created.price_list.reload.price_rules).to be_empty
    end

    it 'updates the owned list in place' do
      post :create, params: { name: 'Tier', price_list: { price_adjustment_percentage: '-10' } }, as: :json
      created = store.catalogs.find_by(name: 'Tier')
      list_id = created.price_list.id

      patch :update,
            params: { id: created.prefixed_id, price_list: { price_adjustment_percentage: '-20' } },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(created.reload.price_list.id).to eq(list_id)
      expect(created.price_list.price_adjustment_percentage).to eq(-20)
    end

    # A released list would price every shopper, since an owned list carries
    # no rules — so removal takes the list with it.
    it 'removes the owned list on an explicit null' do
      post :create, params: { name: 'Tier', price_list: { price_adjustment_percentage: '-10' } }, as: :json
      created = store.catalogs.find_by(name: 'Tier')
      list_id = created.price_list.id

      patch :update, params: { id: created.prefixed_id, price_list: nil }, as: :json

      expect(response).to have_http_status(:ok)
      expect(created.reload.price_list).to be_nil
      expect(Spree::PriceList.where(id: list_id)).to be_empty
    end

    it 'leaves the list alone when the key is omitted' do
      post :create, params: { name: 'Tier', price_list: { price_adjustment_percentage: '-10' } }, as: :json
      created = store.catalogs.find_by(name: 'Tier')

      patch :update, params: { id: created.prefixed_id, name: 'Renamed' }, as: :json

      expect(created.reload.name).to eq('Renamed')
      expect(created.price_list).to be_present
    end

    it 'refuses an invalid adjustment without creating the catalog' do
      expect {
        post :create,
             params: { name: 'Bad tier', price_list: { price_adjustment_percentage: '-100' } },
             as: :json
      }.not_to change { store.catalogs.count }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'clears hand-entered amounts when the payload says to' do
      post :create, params: { name: 'Tier', price_list: { name: 'Fixed' } }, as: :json
      created = store.catalogs.find_by(name: 'Tier')
      variant = spree_variants(:large_mug)
      Spree::Price.create!(variant: variant, currency: 'EUR', amount: 5, price_list: created.price_list)

      patch :update,
            params: { id: created.prefixed_id,
                      price_list: { price_adjustment_percentage: '-15', prices: [] } },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(created.reload.price_list.prices.first.amount).to be_nil
    end

    it 'expands the owned list on read' do
      post :create, params: { name: 'Tier', price_list: { price_adjustment_percentage: '-10' } }, as: :json
      created = store.catalogs.find_by(name: 'Tier')

      get :show, params: { id: created.prefixed_id, expand: 'price_list' }, as: :json

      expect(json_response['price_list']['price_adjustment_percentage']).to eq('-10')
    end
  end

  describe 'GET #index' do
    it 'lists the store catalogs with product counts' do
      Spree::CatalogProduct.create!(product: spree_products(:shirt), catalog: catalog)

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('cat_')
      expect(row['name']).to eq('Wholesale')
      expect(row['products_count']).to eq(1)
    end

    it 'hides catalogs belonging to another store' do
      other = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: spree_stores(:other))

      get :index, as: :json

      expect(json_response['data'].map { |row| row['id'] }).not_to include(other.prefixed_id)
    end

    it 'returns catalogs in list order' do
      Spree::Catalog.create!(active: true, store: store, name: 'Second catalog')
      third = Spree::Catalog.create!(active: true, store: store, name: 'Third catalog')
      third.insert_at(1)
      catalog.insert_at(2)

      get :index, as: :json

      expect(json_response['data'].pluck('name')).to eq(['Third catalog', 'Wholesale', 'Second catalog'])
      expect(json_response['data'].pluck('position')).to eq([1, 2, 3])
    end
  end

  describe 'POST #create' do
    # The list a catalog prices through is stood up inline, in the same
    # request (docs/plans/6.0-catalog-agreement-rework.md).
    it 'creates a catalog with the price list it owns' do
      post :create, params: { name: 'VIP', price_list: { price_adjustment_percentage: '-15' } },
                    as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Catalog.find_by(name: 'VIP').price_list.price_adjustment_percentage).to eq(-15)
    end

    it 'creates a catalog that prices at base' do
      post :create, params: { name: 'VIP' }, as: :json

      expect(response).to have_http_status(:created)
      expect(Spree::Catalog.find_by(name: 'VIP').price_list).to be_nil
    end
  end

  describe 'POST #import_products' do
    it 'copies the price list products into the assortment' do
      product = spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 100 }]) }
      price_list = Spree::PriceList.create!(name: 'Price List 1', store: store).tap { |list| list.add_products([product.id]) }
      catalog.update!(price_list: price_list)

      post :import_products, params: { id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['added_count']).to eq(1)
      expect(catalog.products.reload).to contain_exactly(product)
    end

    it '422s without a price list' do
      post :import_products, params: { id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'POST #create with nested sets' do
    let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

    # The dashboard's create sheet shares the detail page's form, so it sends
    # both keys on every create — empty when the merchant filled neither.
    it 'accepts the sets as empty arrays' do
      post :create, params: { name: 'Fresh', assignments: [], order_minimums: [] }, as: :json

      expect(response).to have_http_status(:created)
    end

    it 'stands a catalog up with its audience and minimums in one request' do
      post :create, params: {
        name: 'Fresh',
        assignments: [{ assignable_type: 'company', assignable_id: company.prefixed_id }],
        order_minimums: [{ currency: 'USD', amount: '500' }]
      }, as: :json

      expect(response).to have_http_status(:created)
      catalog = store.catalogs.find_by(name: 'Fresh')
      expect(catalog.catalog_assignments.map(&:assignable)).to eq([company])
      expect(catalog.order_minimums.pluck(:currency)).to eq(['USD'])
    end
  end

  describe 'PATCH #update with nested sets' do
    let!(:company) { Spree::Company.create!(name: 'Acme Corp 2', store: store) }
    let!(:group) { Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store) }

    it 'saves the audience and the minimums with the catalog' do
      patch :update, params: {
        id: catalog.prefixed_id,
        name: 'Renamed',
        assignments: [{ assignable_type: 'company', assignable_id: company.prefixed_id }],
        order_minimums: [{ currency: 'USD', amount: '500' }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(catalog.reload.name).to eq('Renamed')
      expect(catalog.catalog_assignments.reload.map(&:assignable)).to eq([company])
      expect(catalog.order_minimums.reload.pluck(:currency)).to eq(['USD'])
    end

    # Omitting a key says nothing; sending an empty array clears the set.
    it 'leaves both sets alone when their keys are absent' do
      catalog.catalog_assignments.create!(assignable: company)
      Spree::CatalogOrderMinimum.create!(catalog: catalog, currency: 'USD', amount: 500)

      patch :update, params: { id: catalog.prefixed_id, name: 'Renamed' }, as: :json

      expect(catalog.catalog_assignments.reload.count).to eq(1)
      expect(catalog.order_minimums.reload.count).to eq(1)
    end

    it 'clears a set sent as an empty array' do
      catalog.catalog_assignments.create!(assignable: company)

      patch :update, params: { id: catalog.prefixed_id, assignments: [] }, as: :json

      expect(catalog.catalog_assignments.reload).to be_empty
    end

    # The whole agreement lands together or not at all.
    it 'rolls the catalog back when a nested set is invalid' do
      patch :update, params: {
        id: catalog.prefixed_id,
        name: 'Renamed',
        order_minimums: [{ currency: 'USD', amount: '0' }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(catalog.reload.name).not_to eq('Renamed')
      expect(catalog.order_minimums.reload).to be_empty
    end

    it 'is not found for an audience in another store' do
      foreign = Spree::Company.create!(name: 'Acme Corp 3', store: spree_stores(:other))

      patch :update, params: {
        id: catalog.prefixed_id,
        assignments: [{ assignable_type: 'company', assignable_id: foreign.prefixed_id }]
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end


  describe 'POST #assign' do
    it 'assigns the catalog to a company node' do
      company = Spree::Company.create!(name: 'Acme Corp 4', store: store)

      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'company', assignable_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['assignable_type']).to eq('company')
      expect(json_response['assignable_id']).to eq(company.prefixed_id)
      expect(json_response['assignable_name']).to eq(company.name)
    end

    it 'assigns to a customer group' do
      group = Spree::CustomerGroup.create!(name: 'Customer Group 2', store: store)

      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'customer_group', assignable_id: group.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
    end

    it '404s an audience from another store' do
      foreign = Spree::Company.create!(name: 'Acme Corp 5', store: spree_stores(:other))

      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'company', assignable_id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    # Store scope is not enough: a role that cannot see a company must not be
    # able to assign a catalog to it, and not-found keeps its existence quiet.
    it '404s an audience the caller may not see' do
      company = Spree::Company.create!(name: 'Acme Corp 6', store: store)
      allow_any_instance_of(described_class).to receive(:current_ability).
        and_return(Spree::Ability.new(nil))
      allow_any_instance_of(described_class).to receive(:holds_permission?).and_return(true)

      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'company', assignable_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it '404s an unknown audience type' do
      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'order', assignable_id: 'x' }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'rejects a duplicate assignment' do
      company = Spree::Company.create!(name: 'Acme Corp 7', store: store)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)

      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'company', assignable_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'with a key that may manage products but not read customers' do
    let(:headers) { { 'x-spree-api-key' => create_api_key(name: 'Scoped key', store: store, scopes: scopes).plaintext_token } }
    let(:scopes) { %w[write_products] }
    let!(:company) { Spree::Company.create!(store: store, name: 'Acme Wholesale') }

    it 'refuses to assign the catalog to a company' do
      post :assign, params: { id: catalog.prefixed_id, assignable_type: 'company', assignable_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(catalog.catalog_assignments.reload).to be_empty
    end

    it 'refuses to replace the audience on update' do
      patch :update, params: {
        id: catalog.prefixed_id, assignments: [{ assignable_type: 'company', assignable_id: company.prefixed_id }]
      }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(catalog.catalog_assignments.reload).to be_empty
    end

    it 'leaves the audience alone when saving back the empty one it was shown' do
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)

      patch :update, params: { id: catalog.prefixed_id, name: 'Renamed', assignments: [] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(catalog.reload.name).to eq('Renamed')
      expect(catalog.catalog_assignments.count).to eq(1)
    end

    it 'leaves the audience out of the catalog' do
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)

      get :show, params: { id: catalog.prefixed_id, expand: 'assignments' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).not_to have_key('assignments')
    end

    context 'when the key may also read customers' do
      let(:scopes) { %w[write_products read_customers] }

      it 'assigns the catalog and names the company' do
        post :assign, params: { id: catalog.prefixed_id, assignable_type: 'company', assignable_id: company.prefixed_id }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['assignable_name']).to eq('Acme Wholesale')
      end
    end
  end

  describe 'PATCH #update with an audience the caller may not see' do
    let!(:visible) { Spree::Company.create!(store: store, name: 'Visible Co') }
    let!(:hidden) { Spree::Company.create!(store: store, name: 'Hidden Co') }

    before do
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: visible)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: hidden)

      ability = Object.new.extend(CanCan::Ability)
      ability.can :manage, [Spree::Catalog, Spree::CatalogAssignment]
      ability.can :show, Spree::Company, id: visible.id
      allow_any_instance_of(described_class).to receive(:current_ability).and_return(ability)
    end

    it 'keeps that audience when the rest is cleared' do
      patch :update, params: { id: catalog.prefixed_id, assignments: [] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(catalog.catalog_assignments.reload.map(&:assignable)).to eq([hidden])
    end
  end

  describe 'DELETE #destroy' do
    it 'removes the catalog with its assortment and assignments' do
      Spree::CatalogProduct.create!(product: spree_products(:shirt), catalog: catalog)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: Spree::Company.create!(name: 'Acme Corp 8', store: store))

      delete :destroy, params: { id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::CatalogProduct.count).to eq(0)
      expect(Spree::CatalogAssignment.count).to eq(0)
    end
  end
  describe 'PATCH #activate' do
    it 'puts an assigned catalog into effect' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 5', active: false, store: store)
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: Spree::Company.create!(name: 'Acme Corp 9', store: store))

      patch :activate, params: { id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(catalog.reload).to be_active
    end

    # Activating a catalog nobody is assigned to would reach no buyer.
    it 'refuses a catalog with no audience' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 6', active: false, store: store)

      patch :activate, params: { id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(catalog.reload).not_to be_active
    end

    it '404s a catalog from another store' do
      foreign = Spree::Catalog.create!(name: 'Wholesale Catalog 7', active: true, store: spree_stores(:other))

      patch :activate, params: { id: foreign.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #deactivate' do
    it 'takes the catalog out of effect' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 8', active: true, store: store)

      patch :deactivate, params: { id: catalog.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(catalog.reload).not_to be_active
    end
  end
end
