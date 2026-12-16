require 'spec_helper'

RSpec.describe Spree::AgentTools::RecordReference do
  let(:store) { @default_store }
  let(:admin) { create(:admin_user) }
  let(:keys) { Spree.permissions.catalog_keys }
  let(:ability) do
    held = keys
    Class.new do
      include CanCan::Ability

      define_method(:initialize) { can(:manage, :all) }
      define_method(:permission_keys) { held }
    end.new
  end
  let(:context) { Spree::AgentTools::Context.new(store: store, user: admin, ability: ability) }
  let(:other_store) { create(:store, code: "other-#{SecureRandom.hex(4)}") }

  def resolve(key, value)
    described_class.resolve(Spree::AgentTools::ResourceMap.find(key), value, context)
  end

  it 'resolves an order by its number, in any case' do
    order = create(:completed_order_with_totals, store: store)

    expect(resolve('orders', order.number)).to eq(order.prefixed_id)
    expect(resolve('orders', order.number.downcase)).to eq(order.prefixed_id)
  end

  it 'resolves a customer by email' do
    customer = create(:user, email: 'ana@example.com')

    expect(resolve('customers', 'ANA@example.com')).to eq(customer.prefixed_id)
  end

  # Emails keep the case they were entered in.
  it 'resolves a customer by email whatever case it was stored in' do
    customer = create(:user, email: 'Ana.Smith@Example.com')

    expect(resolve('customers', 'ana.smith@example.com')).to eq(customer.prefixed_id)
  end

  # `sel_studio` has the shape of a seller's id.
  it 'resolves a seller by a slug shaped like an id' do
    seller = create(:seller, store: store, slug: 'sel_studio')

    expect(resolve('sellers', 'sel_studio')).to eq(seller.prefixed_id)
  end

  it 'resolves a product by slug' do
    product = create(:product, store: store, slug: 'linen-shirt')

    expect(resolve('products', 'linen-shirt')).to eq(product.prefixed_id)
  end

  # A merchant may paste the storefront link of any of the store's locales.
  context "with a slug in another of the store's locales" do
    let(:store) { create(:store, code: "multilingual-#{SecureRandom.hex(4)}") }

    before { store.default_market.update!(default_locale: 'en', supported_locales: %w[en de]) }

    it 'resolves the product' do
      product = create(:product, store: store, slug: 'linen-shirt')
      Mobility.with_locale(:de) { product.update!(name: 'Leinenhemd', slug: 'leinenhemd') }

      expect(resolve('products', 'leinenhemd')).to eq(product.prefixed_id)
    end

    it 'resolves the product by a translated slug it has since replaced' do
      product = create(:product, store: store, slug: 'linen-shirt')
      Mobility.with_locale(:de) { product.update!(name: 'Leinenhemd', slug: 'leinenhemd') }
      Mobility.with_locale(:de) { product.update!(slug: 'leinen-oberhemd') }

      expect(resolve('products', 'leinenhemd')).to eq(product.prefixed_id)
    end
  end

  it 'resolves a product by a slug it has since replaced' do
    product = create(:product, store: store, slug: 'linen-shirt')
    product.update!(slug: 'linen-overshirt')

    expect(resolve('products', 'linen-shirt')).to eq(product.prefixed_id)
  end

  it 'resolves a category by a permalink it has since replaced' do
    category = create(:category, name: 'Shoes', permalink: 'shoes')
    category.update!(permalink: 'footwear')

    expect(resolve('categories', 'shoes')).to eq(category.prefixed_id)
  end

  it 'returns a prefixed id that names a record as it is' do
    order = create(:completed_order_with_totals, store: store)

    expect(resolve('orders', order.prefixed_id)).to eq(order.prefixed_id)
    expect(resolve('orders', Spree::Order.prefixed_id_for(order.id + 1_000))).to be_nil
  end

  it 'never reads digits alone as a database id' do
    order = create(:completed_order_with_totals, store: store)

    expect(resolve('orders', order.id.to_s)).to be_nil
  end

  it "does not resolve another store's records" do
    order = create(:completed_order_with_totals, store: other_store)
    product = create(:product, store: other_store, slug: 'foreign-shirt')

    expect(resolve('orders', order.number)).to be_nil
    expect(resolve('products', product.slug)).to be_nil
  end

  context 'without permission to read the resource' do
    let(:keys) { %w[read_products] }

    it 'resolves nothing' do
      expect(resolve('orders', create(:completed_order_with_totals, store: store).number)).to be_nil
    end
  end
end
