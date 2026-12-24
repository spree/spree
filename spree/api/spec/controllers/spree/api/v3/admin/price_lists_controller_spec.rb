require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PriceListsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:price_list) { Spree::PriceList.create!(store: store, name: 'Wholesale') }

  before { request.headers.merge!(headers) }

  # A percentage adjustment lives only on a list a catalog owns — the
  # assortment is what scopes it to products. Standalone, it would put the
  # whole store on sale (docs/plans/6.0-price-list-automatic-pricing.md).
  describe 'automatic pricing attributes' do
    it 'refuses a percentage on a standalone list' do
      post :create, params: { name: 'Wholesale minus 15', price_adjustment_percentage: '-15.0' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(store.price_lists.find_by(name: 'Wholesale minus 15')).to be_nil

      patch :update, params: { id: price_list.prefixed_id, price_adjustment_percentage: '10.5' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(price_list.reload.price_adjustment_percentage).to be_nil
    end

    it 'still exposes the fields, read-only in effect, on an owned list' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
      owned = Spree::PriceList.create!(name: 'Price List 2', store: store, catalog: catalog, price_adjustment_percentage: -15)

      get :show, params: { id: owned.prefixed_id }, as: :json

      expect(json_response['price_adjustment_percentage']).to eq('-15')
      expect(json_response['automatic_pricing']).to be true
    end
  end

  # Bands on the percentage: "5% off, 10% from ten, 20% from fifty" written
  # as one agreement (docs/plans/6.0-volume-pricing.md).
  describe 'quantity bands on the percentage' do
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store) }
    let(:owned) do
      Spree::PriceList.create!(
        name: 'Price List 3',
        store: store,
        catalog: catalog,
        price_adjustment_percentage: -5
      )
    end

    it 'writes a ladder of bands and reads it back' do
      patch :update,
            params: {
              id: owned.prefixed_id,
              price_adjustment_tiers: [
                { min_quantity: 10, percentage: '-10.0' },
                { min_quantity: 50, percentage: '-20.0' }
              ]
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(owned.reload.price_adjustment_tiers.map { |t| [t.min_quantity, t.percentage.to_s] }).
        to eq([[10, '-10.0'], [50, '-20.0']])
      expect(json_response['price_adjustment_tiers'].map { |t| t['min_quantity'] }).to eq([10, 50])
    end

    # The payload is the whole ladder, so a band left out is one the merchant
    # removed.
    it 'removes a band the payload leaves out' do
      Spree::PriceAdjustmentTier.create!(price_list: owned, min_quantity: 10, percentage: -10)
      Spree::PriceAdjustmentTier.create!(price_list: owned, min_quantity: 50, percentage: -20)

      patch :update,
            params: { id: owned.prefixed_id, price_adjustment_tiers: [{ min_quantity: 10, percentage: '-12.0' }] },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(owned.reload.price_adjustment_tiers.map(&:min_quantity)).to eq([10])
    end

    it 'clears the ladder on an empty array' do
      Spree::PriceAdjustmentTier.create!(price_list: owned, min_quantity: 10, percentage: -10)

      patch :update, params: { id: owned.prefixed_id, price_adjustment_tiers: [] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(owned.reload.price_adjustment_tiers).to be_empty
    end

    # Bands are the same percentage asked at a quantity, so a standalone list
    # is refused them for the same reason it is refused the column.
    it 'refuses bands on a standalone list' do
      patch :update,
            params: { id: price_list.prefixed_id, price_adjustment_tiers: [{ min_quantity: 10, percentage: '-10.0' }] },
            as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(price_list.reload.price_adjustment_tiers).to be_empty
    end
  end

  describe 'GET #index' do
    it 'returns price lists in list order' do
      Spree::PriceList.create!(store: store, name: 'Second list')
      third = Spree::PriceList.create!(store: store, name: 'Third list')
      third.insert_at(1)
      price_list.insert_at(2)

      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('name')).to eq(['Third list', 'Wholesale', 'Second list'])
      expect(json_response['data'].pluck('position')).to eq([1, 2, 3])
    end

    it 'counts a product priced on several variants once' do
      product = spree_products(:shirt)
      [product.default_variant, Spree::Variant.create!(
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product
      )].each do |variant|
        Spree::Price.create!(variant: variant, price_list: price_list, currency: 'USD', amount: 10)
      end

      get :index, as: :json
      expect(json_response['data'].first).to include('products_count' => 1, 'prices_count' => 2)

      get :show, params: { id: price_list.prefixed_id }, as: :json
      expect(json_response).to include('products_count' => 1, 'prices_count' => 2)
    end
  end

  describe 'POST #create — one-shot creation' do
    let(:customer_group) { Spree::CustomerGroup.create!(name: 'Customer Group 1', store: store) }

    context 'admin UI shape (rules)' do
      it 'persists metadata and rules in one request' do
        post :create,
             params: {
               name: 'EU wholesale',
               description: 'B2B verified customers',
               match_policy: 'all',
               rules: [
                 {
                   type: 'customer_group_rule',
                   preferences: { customer_group_ids: [customer_group.prefixed_id] }
                 },
                 { type: 'volume_rule', preferences: { min_quantity: 10 } }
               ]
             },
             as: :json

        expect(response).to have_http_status(:created)
        list = Spree::PriceList.for_store(store).find_by!(name: 'EU wholesale')
        expect(list.match_policy).to eq('all')
        expect(list.price_rules.length).to eq(2)
        cg_rule = list.price_rules.find { |r| r.is_a?(Spree::PriceRules::CustomerGroupRule) }
        volume_rule = list.price_rules.find { |r| r.is_a?(Spree::PriceRules::VolumeRule) }
        # Preferences are normalized to string-coerced raw IDs by the
        # rule's `parse_on_set` decoder — prefixed `cg_…` IDs come in
        # off the wire and land as `customer_group.id.to_s` in storage.
        expect(cg_rule.preferred_customer_group_ids).to contain_exactly(customer_group.id.to_s)
        expect(volume_rule.preferred_min_quantity).to eq(10)
      end
    end

    context 'server-to-server shape (rules + prices)' do
      # The natural API shape when the caller already knows per-variant
      # prices. Variants in `prices` implicitly become part of the list
      # via the unique-key upsert — no separate membership round trip.
      let(:product) { spree_products(:shirt) }
      let(:variant_a) { product.default_variant }
      let(:variant_b) { Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }

      it 'persists metadata, rules, and prices in one request' do
        post :create,
             params: {
               name: 'EU wholesale',
               match_policy: 'all',
               rules: [{ type: 'volume_rule', preferences: { min_quantity: 10 } }],
               prices: [
                 {
                   variant_id: variant_a.prefixed_id,
                   currency: 'USD',
                   amount: '19.99',
                   compare_at_amount: '24.99'
                 },
                 {
                   variant_id: variant_b.prefixed_id,
                   currency: 'USD',
                   amount: '21.99'
                 }
               ]
             },
             as: :json

        expect(response).to have_http_status(:created)
        list = Spree::PriceList.for_store(store).find_by!(name: 'EU wholesale')

        rows = list.prices.where(currency: 'USD').to_a
        a_row = rows.find { |r| r.variant_id == variant_a.id }
        b_row = rows.find { |r| r.variant_id == variant_b.id }
        expect(a_row.amount).to eq(BigDecimal('19.99'))
        expect(a_row.compare_at_amount).to eq(BigDecimal('24.99'))
        expect(b_row.amount).to eq(BigDecimal('21.99'))

        expect(list.price_rules.length).to eq(1)
        expect(list.price_rules.first).to be_a(Spree::PriceRules::VolumeRule)
      end
    end

    context 'cross-store IDOR — membership in another store' do
      let(:other_store) { spree_stores(:other) }
      let(:foreign_product) { spree_products(:elsewhere) }
      let(:foreign_variant) { foreign_product.default_variant }

      it 'ignores another store\'s variant in nested prices' do
        post :create,
             params: {
               name: 'Sneaky price list',
               match_policy: 'all',
               prices: [{ variant_id: foreign_variant.prefixed_id, currency: 'USD', amount: '0.01' }]
             },
             as: :json

        expect(response).to have_http_status(:created)
        list = Spree::PriceList.for_store(store).find_by!(name: 'Sneaky price list')
        expect(list.prices.where(variant_id: foreign_variant.id)).to be_empty
      end
    end
  end

  describe 'POST #create — per rule type' do
    # Covers every registered subclass in `Spree.pricing.rules`. Each
    # case asserts the rule persists as the right STI subclass, that
    # wire preferences land in the model with the expected coercion
    # (prefixed IDs decoded, scalars typed), and that the API embed is
    # present where applicable.
    #
    # `list_name` is unique per context to keep `find_by!` deterministic
    # under random spec ordering — the suite has many "EU wholesale"
    # callsites and `let!(:price_list)` already seeds another list.
    let(:created_list) { Spree::PriceList.for_store(store).find_by!(name: list_name) }
    let(:base_params) { { name: list_name, match_policy: 'all' } }

    context 'volume_rule' do
      let(:list_name) { 'Volume list' }

      it 'persists min_quantity / max_quantity as integers' do
        post :create,
             params: base_params.merge(
               rules: [{ type: 'volume_rule', preferences: { min_quantity: 5, max_quantity: 25 } }]
             ),
             as: :json

        expect(response).to have_http_status(:created)
        rule = created_list.price_rules.first
        expect(rule).to be_a(Spree::PriceRules::VolumeRule)
        expect(rule.preferred_min_quantity).to eq(5)
        expect(rule.preferred_max_quantity).to eq(25)
      end

      it 'accepts a nil max_quantity (unbounded ceiling)' do
        post :create,
             params: base_params.merge(
               rules: [{ type: 'volume_rule', preferences: { min_quantity: 3, max_quantity: nil } }]
             ),
             as: :json

        expect(response).to have_http_status(:created)
        rule = created_list.price_rules.first
        expect(rule.preferred_min_quantity).to eq(3)
        expect(rule.preferred_max_quantity).to be_nil
      end
    end

    # NOTE: market_rule wire-decoding is covered by the model spec —
    # `Spree::PriceRules::MarketRule#preferred_market_ids=` (see
    # `spec/models/spree/price_rules/market_rule_spec.rb`). The
    # controller-level coverage uses customer_group_rule, which needs no
    # delivery zone or method.

    context 'customer_group_rule' do
      let(:list_name) { 'Customer group list' }
      let(:customer_group) { Spree::CustomerGroup.create!(name: 'Customer Group 2', store: store) }
      let(:other_group) { Spree::CustomerGroup.create!(name: 'Customer Group 3', store: store) }

      it 'decodes prefixed customer-group IDs to raw IDs in storage' do
        post :create,
             params: base_params.merge(
               rules: [{
                 type: 'customer_group_rule',
                 preferences: { customer_group_ids: [customer_group.prefixed_id, other_group.prefixed_id] }
               }]
             ),
             as: :json

        expect(response).to have_http_status(:created)
        rule = created_list.price_rules.first
        expect(rule).to be_a(Spree::PriceRules::CustomerGroupRule)
        expect(rule.preferred_customer_group_ids).to contain_exactly(customer_group.id.to_s, other_group.id.to_s)
        expect(rule.customer_groups).to contain_exactly(customer_group, other_group)
      end

      it 'refuses an unknown customer-group ID' do
        post :create,
             params: base_params.merge(
               rules: [{
                 type: 'customer_group_rule',
                 preferences: { customer_group_ids: ['cg_doesnotexist'] }
               }]
             ),
             as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('invalid_preferences')
      end
    end

    context 'user_rule' do
      # Wire shorthand is `user_rule` (legacy preference column name);
      # the SPA labels it "Customer rule".
      let(:list_name) { 'User list' }
      let(:user) { spree_customers(:jane) }
      let(:other_user) { spree_customers(:sam) }

      it 'decodes prefixed user IDs to raw IDs in storage' do
        post :create,
             params: base_params.merge(
               rules: [{
                 type: 'user_rule',
                 preferences: { user_ids: [user.prefixed_id, other_user.prefixed_id] }
               }]
             ),
             as: :json

        expect(response).to have_http_status(:created)
        rule = created_list.price_rules.first
        expect(rule).to be_a(Spree::PriceRules::UserRule)
        expect(rule.preferred_user_ids).to contain_exactly(user.id.to_s, other_user.id.to_s)
        expect(rule.users).to contain_exactly(user, other_user)
      end

      it 'refuses an unknown user ID' do
        post :create,
             params: base_params.merge(
               rules: [{ type: 'user_rule', preferences: { user_ids: ['cus_doesnotexist'] } }]
             ),
             as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('invalid_preferences')
      end
    end

    context 'duplicate rule types in a single payload' do
      let(:list_name) { 'Dup rule list' }

      it 'rejects two rules of the same type on one list' do
        post :create,
             params: base_params.merge(
               rules: [
                 { type: 'volume_rule', preferences: { min_quantity: 1 } },
                 { type: 'volume_rule', preferences: { min_quantity: 2 } }
               ]
             ),
             as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'PATCH #update — rule reconciliation per rule type' do
    # The flat payload contract: existing rules update in place when
    # matched by id; rules omitted from the payload get destroyed.
    let(:customer_group) { Spree::CustomerGroup.create!(name: 'Customer Group 4', store: store) }

    it 'updates a volume_rule in place when matched by id' do
      rule = price_list.price_rules.create!(
        type: 'Spree::PriceRules::VolumeRule', preferences: { min_quantity: 1 }
      )

      patch :update,
            params: {
              id: price_list.prefixed_id,
              rules: [{ id: rule.prefixed_id, type: 'volume_rule', preferences: { min_quantity: 50 } }]
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(rule.reload.preferred_min_quantity).to eq(50)
    end

    it 'replaces customer_group_ids on an existing customer_group_rule' do
      rule = price_list.price_rules.create!(type: 'Spree::PriceRules::CustomerGroupRule')
      rule.preferred_customer_group_ids = [customer_group.id]
      rule.save!
      other_group = Spree::CustomerGroup.create!(name: 'Customer Group 5', store: store)

      patch :update,
            params: {
              id: price_list.prefixed_id,
              rules: [{
                id: rule.prefixed_id,
                type: 'customer_group_rule',
                preferences: { customer_group_ids: [other_group.prefixed_id] }
              }]
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(rule.reload.preferred_customer_group_ids).to contain_exactly(other_group.id.to_s)
    end

    it 'destroys rules omitted from the payload' do
      kept = price_list.price_rules.create!(
        type: 'Spree::PriceRules::VolumeRule', preferences: { min_quantity: 1 }
      )
      removed = price_list.price_rules.create!(type: 'Spree::PriceRules::MarketRule')

      patch :update,
            params: {
              id: price_list.prefixed_id,
              rules: [{ id: kept.prefixed_id, type: 'volume_rule' }]
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(price_list.price_rules.pluck(:id)).to eq([kept.id])
      expect(Spree::PriceRule.find_by(id: removed.id)).to be_nil
    end

    it 'destroys all rules when given an empty array' do
      price_list.price_rules.create!(
        type: 'Spree::PriceRules::VolumeRule', preferences: { min_quantity: 1 }
      )

      patch :update,
            params: { id: price_list.prefixed_id, rules: [] },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(price_list.reload.price_rules).to be_empty
    end

    it 'adds a new rule alongside an existing one in a single PATCH' do
      existing = price_list.price_rules.create!(
        type: 'Spree::PriceRules::VolumeRule', preferences: { min_quantity: 1 }
      )

      patch :update,
            params: {
              id: price_list.prefixed_id,
              rules: [
                { id: existing.prefixed_id, type: 'volume_rule', preferences: { min_quantity: 1 } },
                {
                  type: 'customer_group_rule',
                  preferences: { customer_group_ids: [customer_group.prefixed_id] }
                }
              ]
            },
            as: :json

      expect(response).to have_http_status(:ok)
      rules = price_list.reload.price_rules
      expect(rules.length).to eq(2)
      cg_rule = rules.find { |r| r.is_a?(Spree::PriceRules::CustomerGroupRule) }
      expect(cg_rule.preferred_customer_group_ids).to contain_exactly(customer_group.id.to_s)
    end

    it 'refuses a rule with an unknown type, naming the accepted ones, and keeps the list as it was' do
      patch :update,
            params: {
              id: price_list.prefixed_id,
              rules: [
                { type: 'volume_rule', preferences: { min_quantity: 2 } },
                { type: 'Spree::PriceRules::MarketRule' }
              ]
            },
            as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']['/rules/1/type'].first).to include('is not a price rule offered here', 'market_rule')
      expect(price_list.reload.price_rules).to be_empty
    end
  end

  describe 'extension-contributed attributes' do
    around do |example|
      original = Spree::PriceList.additional_permitted_attributes
      example.run
      Spree::PriceList.additional_permitted_attributes = original
    end

    it 'permits an attribute the model declares' do
      Spree::PriceList.additional_permitted_attributes += [:erp_reference]

      expect_any_instance_of(described_class).to receive(:permitted_params).at_least(:once).and_wrap_original do |original|
        result = original.call
        expect(result.keys).to include('erp_reference')
        result.except('erp_reference')
      end

      patch :update, params: { id: price_list.prefixed_id, erp_reference: 'PL-42' }, as: :json

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'PATCH #update — prices nullability contract' do
    let(:product) { spree_products(:shirt) }
    let(:variant) { product.default_variant }
    # Seed an existing override so we can prove it survives or gets
    # cleared depending on the request shape.
    let!(:price) do
      price_list.prices.create!(
        variant: variant,
        currency: 'USD',
        amount: BigDecimal('42.00'),
        compare_at_amount: BigDecimal('50.00')
      )
    end

    context 'when the prices key is omitted entirely' do
      # The naive bug is: `prices=` runs unconditionally and treats a
      # missing key the same as `[]`, blanking everything out. Guard
      # against it by leaving the rest of the update alone.
      it 'leaves existing overrides untouched' do
        patch :update, params: { id: price_list.prefixed_id, name: 'Renamed' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(price_list.reload.name).to eq('Renamed')
        expect(price.reload.amount).to eq(BigDecimal('42.00'))
        expect(price.compare_at_amount).to eq(BigDecimal('50.00'))
      end
    end

    context 'when prices is explicitly an empty array' do
      # The flip side: an empty array is a clear-intent signal. The
      # spreadsheet UI uses this when the user wipes every cell and saves.
      it 'clears amount and compare_at_amount on every existing override' do
        patch :update, params: { id: price_list.prefixed_id, prices: [] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(price.reload.amount).to be_nil
        expect(price.compare_at_amount).to be_nil
      end

      it 'keeps the price rows themselves' do
        # The unique index on (variant_id, currency, price_list_id) means
        # we can't safely hard-delete and re-create the row on the next
        # save — so the clear-intent path nulls amounts in place.
        expect {
          patch :update, params: { id: price_list.prefixed_id, prices: [] }, as: :json
        }.not_to change { price_list.prices.count }
      end
    end

    context 'when prices carries an upsert row' do
      it 'updates the listed row only' do
        patch :update,
              params: {
                id: price_list.prefixed_id,
                prices: [{
                  id: price.prefixed_id,
                  variant_id: variant.prefixed_id,
                  currency: 'USD',
                  amount: '19.99',
                  compare_at_amount: '24.99'
                }]
              },
              as: :json

        expect(response).to have_http_status(:ok)
        expect(price.reload.amount).to eq(BigDecimal('19.99'))
        expect(price.compare_at_amount).to eq(BigDecimal('24.99'))
      end

      it 'ignores rows whose id is not in this list' do
        other_list = Spree::PriceList.create!(name: 'Price List 6', store: store)
        foreign_price = other_list.prices.create!(
          variant: variant, currency: 'USD', amount: BigDecimal('1.00')
        )

        patch :update,
              params: {
                id: price_list.prefixed_id,
                prices: [{ id: foreign_price.prefixed_id, amount: '9.99' }]
              },
              as: :json

        expect(response).to have_http_status(:ok)
        # The foreign row was not in this list's `prices` scope, so the
        # bulk upsert silently skipped it rather than reaching across.
        expect(foreign_price.reload.amount).to eq(BigDecimal('1.00'))
      end
    end
  end
end
