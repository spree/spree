require 'spec_helper'

RSpec.describe Spree::AgentTools::RecordReference do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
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
  let(:other_store) do
    Spree::Store.create!(
      name: 'Other Store 1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      code: "other-#{SecureRandom.hex(4)}"
    )
  end

  def resolve(key, value)
    described_class.resolve(Spree::AgentTools::ResourceMap.find(key), value, context)
  end

  it 'resolves an order by its number, in any case' do
    order = spree_orders(:placed)

    expect(resolve('orders', order.number)).to eq(order.prefixed_id)
    expect(resolve('orders', order.number.downcase)).to eq(order.prefixed_id)
  end

  it 'resolves a customer by email' do
    customer = spree_customers(:ana)

    expect(resolve('customers', 'ANA@example.com')).to eq(customer.prefixed_id)
  end

  # Emails keep the case they were entered in.
  it 'resolves a customer by email whatever case it was stored in' do
    customer = Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      email: 'Ana.Smith@Example.com'
    )

    expect(resolve('customers', 'ana.smith@example.com')).to eq(customer.prefixed_id)
  end

  # `sel_studio` has the shape of a seller's id.
  it 'resolves a seller by a slug shaped like an id' do
    seller = Spree::Seller.create!(name: 'Seller 1', store: store, slug: 'sel_studio')

    expect(resolve('sellers', 'sel_studio')).to eq(seller.prefixed_id)
  end

  it 'resolves a product by slug' do
    product = Spree::Product.create!(
      name: 'Product 1',
      sku: 'PRODUCT-1',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: store,
      slug: 'linen-shirt'
    )

    expect(resolve('products', 'linen-shirt')).to eq(product.prefixed_id)
  end

  # A merchant may paste the storefront link of any of the store's locales.
  context "with a slug in another of the store's locales" do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 2',
        url: 'other2.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "multilingual-#{SecureRandom.hex(4)}"
      )
    end

    before { store.default_market.update!(default_locale: 'en', supported_locales: %w[en de]) }

    it 'resolves the product' do
      product = Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store,
        slug: 'linen-shirt'
      )
      Mobility.with_locale(:de) { product.update!(name: 'Leinenhemd', slug: 'leinenhemd') }

      expect(resolve('products', 'leinenhemd')).to eq(product.prefixed_id)
    end

    it 'resolves the product by a translated slug it has since replaced' do
      product = Spree::Product.create!(
        name: 'Product 3',
        sku: 'PRODUCT-3',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store,
        slug: 'linen-shirt'
      )
      Mobility.with_locale(:de) { product.update!(name: 'Leinenhemd', slug: 'leinenhemd') }
      Mobility.with_locale(:de) { product.update!(slug: 'leinen-oberhemd') }

      expect(resolve('products', 'leinenhemd')).to eq(product.prefixed_id)
    end
  end

  it 'resolves a product by a slug it has since replaced' do
    product = Spree::Product.create!(
      name: 'Product 4',
      sku: 'PRODUCT-4',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: store,
      slug: 'linen-shirt'
    )
    product.update!(slug: 'linen-overshirt')

    expect(resolve('products', 'linen-shirt')).to eq(product.prefixed_id)
  end

  it 'resolves a category by a permalink it has since replaced' do
    category = Spree::Category.create!(name: 'Shoes', permalink: 'shoes')
    category.update!(permalink: 'footwear')

    expect(resolve('categories', 'shoes')).to eq(category.prefixed_id)
  end

  it 'returns a prefixed id that names a record as it is' do
    order = spree_orders(:placed)

    expect(resolve('orders', order.prefixed_id)).to eq(order.prefixed_id)
    expect(resolve('orders', Spree::Order.prefixed_id_for(order.id + 1_000))).to be_nil
  end

  it 'never reads digits alone as a database id' do
    order = spree_orders(:placed)

    expect(resolve('orders', order.id.to_s)).to be_nil
  end

  it "does not resolve another store's records" do
    order = spree_orders(:other_placed).tap { |order| order.update_columns(store_id: other_store.id) }
    product = Spree::Product.create!(
      name: 'Product 5',
      sku: 'PRODUCT-5',
      status: 'active',
      prices: [{ currency: 'USD', amount: 19.99 }],
      store: other_store,
      slug: 'foreign-shirt'
    )

    expect(resolve('orders', order.number)).to be_nil
    expect(resolve('products', product.slug)).to be_nil
  end

  context 'without permission to read the resource' do
    let(:keys) { %w[read_products] }

    it 'resolves nothing' do
      expect(resolve('orders', spree_orders(:placed).number)).to be_nil
    end
  end
end
