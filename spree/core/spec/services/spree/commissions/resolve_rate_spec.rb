require 'spec_helper'

RSpec.describe Spree::Commissions::ResolveRate do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:other_seller) { spree_sellers(:lakeside) }
  let(:product) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }
  let(:order) { spree_orders(:empty).tap { |order| order.update!(currency: 'USD') } }
  let(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: product.default_variant) }

  def resolve(currency: 'USD')
    described_class.call(line_item: line_item, seller: seller, store: store, currency: currency).value
  end

  it 'returns nothing when the marketplace has configured no rates' do
    expect(resolve).to be_nil
  end

  it 'takes an untargeted rate as the marketplace default' do
    rate = Spree::CommissionRate.create!(name: 'Commission rate 1', kind: 'percentage', value: 10, store: store)

    expect(resolve).to eq(rate)
  end

  it 'ignores a disabled rate' do
    Spree::CommissionRate.create!(name: 'Commission rate 2', kind: 'percentage', value: 10, enabled: false, store: store)

    expect(resolve).to be_nil
  end

  it 'ignores another store rates' do
    Spree::CommissionRate.create!(name: 'Commission rate 3', kind: 'percentage', value: 10, store: spree_stores(:other))

    expect(resolve).to be_nil
  end

  # Precedence is the operator's own ordering, not a hardcoded ladder.
  it 'takes the first match in list order' do
    later = Spree::CommissionRate.create!(name: 'Commission rate 4', kind: 'percentage', value: 10, store: store)
    winner = Spree::CommissionRate.create!(
      name: 'Commission rate 5',
      kind: 'percentage',
      value: 10,
      store: store
    ) # created last, so top of list

    expect(described_class.candidates_for(store)).to eq([winner, later])
    expect(resolve).to eq(winner)
  end

  it 'skips a higher-placed rate whose targeting does not match' do
    fallback = Spree::CommissionRate.create!(name: 'Commission rate 6', kind: 'percentage', value: 10, store: store)
    mismatched = Spree::CommissionRate.create!(name: 'Commission rate 7', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::SellerRule.create!(commission_rate: mismatched, preferred_seller_ids: [other_seller.id])

    expect(resolve).to eq(fallback)
  end

  # Which rule type a rate names decides nothing — a seller-targeted rate
  # placed above a product-targeted one wins, and that is the point of making
  # the order editable rather than inferring specificity.
  it 'lets the operator order beat any notion of how specific a rule is' do
    product_rate = Spree::CommissionRate.create!(name: 'Commission rate 8', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::ProductRule.create!(commission_rate: product_rate).products << product
    seller_rate = Spree::CommissionRate.create!(name: 'Commission rate 9', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::SellerRule.create!(commission_rate: seller_rate, preferred_seller_ids: [seller.id])

    expect(resolve).to eq(seller_rate)

    product_rate.move_to_top

    expect(resolve).to eq(product_rate)
  end

  # A rate with no rules matches everything, so anything under it is
  # unreachable. It belongs at the bottom, and the seed puts it there.
  it 'lets an untargeted rate shadow everything below it' do
    targeted = Spree::CommissionRate.create!(name: 'Commission rate 10', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::ProductRule.create!(commission_rate: targeted).products << product
    catch_all = Spree::CommissionRate.create!(
      name: 'Commission rate 11',
      kind: 'percentage',
      value: 10,
      store: store
    ) # top of list

    expect(resolve).to eq(catch_all)

    catch_all.move_to_bottom

    expect(resolve).to eq(targeted)
  end

  it 'matches a rate targeting the seller' do
    rate = Spree::CommissionRate.create!(name: 'Commission rate 12', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])

    expect(resolve).to eq(rate)
  end

  it 'matches a rate targeting the product' do
    rate = Spree::CommissionRate.create!(name: 'Commission rate 13', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::ProductRule.create!(commission_rate: rate).products << product

    expect(resolve).to eq(rate)
  end

  it 'matches a rate targeting the product category' do
    category = Spree::Category.create!(name: 'Category 1')
    product.categories << category
    rate = Spree::CommissionRate.create!(name: 'Commission rate 14', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::CategoryRule.create!(commission_rate: rate, preferred_category_ids: [category.id])

    expect(resolve).to eq(rate)
  end

  # A rate on a parent category governs everything filed beneath it, so a
  # marketplace does not have to restate the rule on every new leaf.
  it 'matches a rate targeting an ancestor of the product category' do
    parent = Spree::Category.create!(name: 'Category 2')
    child = Spree::Category.create!(name: 'Category 3', parent: parent, taxonomy: parent.taxonomy)
    product.categories << child
    rate = Spree::CommissionRate.create!(name: 'Commission rate 15', kind: 'percentage', value: 10, store: store)
    Spree::CommissionRules::CategoryRule.create!(commission_rate: rate, preferred_category_ids: [parent.id])

    expect(resolve).to eq(rate)
  end

  # Walking a nested set is a query per category, so the ancestors are resolved
  # for the whole order at once. That batching has to give exactly what asking
  # each category on its own would.
  describe '.categories_for' do
    it 'gives each product its categories and their ancestors' do
      root = Spree::Category.create!(name: 'Category 4')
      middle = Spree::Category.create!(name: 'Category 5', parent: root, taxonomy: root.taxonomy)
      leaf = Spree::Category.create!(name: 'Category 6', parent: middle, taxonomy: root.taxonomy)
      unrelated = Spree::Category.create!(name: 'Category 7')

      deep = spree_products(:cap)
      deep.categories << leaf
      wide = spree_products(:belt)
      wide.categories << unrelated
      wide.categories << middle

      resolved = described_class.categories_for([deep, wide])

      [deep, wide].each do |product|
        one_at_a_time = product.categories.flat_map { |c| c.self_and_ancestors.to_a }.uniq

        expect(resolved[product.id].map(&:id)).to match_array(one_at_a_time.map(&:id))
      end
    end

    it 'gives a product with no categories an empty list' do
      bare = spree_products(:cap)

      expect(described_class.categories_for([bare])).to eq(bare.id => [])
    end

    it 'resolves nothing for nothing' do
      expect(described_class.categories_for([])).to eq({})
    end

    # Nested-set bounds only mean something inside the tree that assigned them,
    # so another store's category can enclose this one by coincidence. Letting
    # it through would make a rate targeting that category match a sale in a
    # different store entirely.
    it 'never reaches into another store tree' do
      other_store = spree_stores(:other)

      root = Spree::Category.create!(name: 'Category 8', store: store)
      leaf = Spree::Category.create!(name: 'Category 9', parent: root, taxonomy: root.taxonomy, store: store)

      # Deep enough that its root's bounds enclose the other store's leaf.
      foreign_root = Spree::Category.create!(name: 'Category 10', store: other_store)
      foreign_branch = Spree::Category.create!(
        name: 'Category 11',
        parent: foreign_root,
        taxonomy: foreign_root.taxonomy,
        store: other_store
      )
      Spree::Category.create!(name: 'Category 12', parent: foreign_branch, taxonomy: foreign_root.taxonomy, store: other_store)
      foreign_leaf = Spree::Category.create!(
        name: 'Category 13',
        parent: foreign_root,
        taxonomy: foreign_root.taxonomy,
        store: other_store
      )

      mine = spree_products(:cap)
      mine.categories << leaf
      theirs = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: other_store
      )
      theirs.categories << foreign_leaf

      # Both stores in one call is what fills the pool with foreign rows.
      resolved = described_class.categories_for([mine, theirs])

      expect(resolved[mine.id].map(&:store_id).uniq).to eq([store.id])
      expect(resolved[theirs.id].map(&:store_id).uniq).to eq([other_store.id])
    end
  end

  describe 'currency' do
    it 'passes over a fixed rate priced in another currency' do
      fallback = Spree::CommissionRate.create!(name: 'Commission rate 16', kind: 'percentage', value: 10, store: store)
      # Top of the list, but states no dollar amount — so a dollar sale falls
      # past it rather than being charged a euro figure.
      Spree::CommissionRate.create!(name: 'Flat fee', store: store, kind: 'fixed', amounts: { 'EUR' => 3 })

      expect(resolve(currency: 'USD')).to eq(fallback)
    end

    it 'accepts a percentage rate in any currency' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 17', value: 10, store: store, kind: 'percentage')

      expect(resolve(currency: 'EUR')).to eq(rate)
    end
  end
end
