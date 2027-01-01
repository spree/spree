require 'spec_helper'

RSpec.describe Spree::SampleData::Loader, type: :service, without_global_store: true do
  # The catalog is loaded once for the whole group, outside the per-example
  # transactions, so the group wraps it in a transaction of its own and rolls
  # it back afterwards.
  before(:all) do
    ActiveRecord::Base.lease_connection.begin_transaction(joinable: false)
    # The seed only mints an admin with explicit credentials (no dummy
    # defaults since 6.0), and the sample-data imports need one as owner.
    # ENV is process-global, so the originals are restored rather than
    # deleted — another suite may have set them.
    original_email = ENV['ADMIN_EMAIL']
    original_password = ENV['ADMIN_PASSWORD']
    ENV['ADMIN_EMAIL'] = 'sample-admin@example.com'
    ENV['ADMIN_PASSWORD'] = 'Secret123!'

    # Loaded into a store that is not the default one, so the default store
    # has to stay empty. It exists before the seeds so they provision it too.
    Spree::Seeds::Stores.call
    @store = create_store(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com', default: false)
    Spree::Seeds::All.call
    @store.add_user(Spree.admin_user_class.first)

    described_class.call(store: @store)
  ensure
    original_email.nil? ? ENV.delete('ADMIN_EMAIL') : ENV['ADMIN_EMAIL'] = original_email
    original_password.nil? ? ENV.delete('ADMIN_PASSWORD') : ENV['ADMIN_PASSWORD'] = original_password
  end

  after(:all) do
    ActiveRecord::Base.lease_connection.rollback_transaction
  end

  # A store that sells in euros only.
  let(:euro_store) do
    create_store(
      name: 'Euro Store',
      code: 'euro',
      url: 'euro.example.com'
    ).tap { |store| store.default_market.update!(currency: 'EUR') }
  end

  def euro_product(name, currency:)
    create_product(name: name, sku: name.parameterize, store: euro_store, prices: [{ currency: currency, amount: 19.99 }])
  end

  it 'creates products' do
    expect(Spree::Product.count).to be > 30
  end

  it 'loads everything into the given store and leaves the default store empty' do
    default_store = Spree::Store.default

    aggregate_failures do
      expect(default_store).not_to eq(@store)
      expect(Spree::Product.where.not(store: @store)).to be_empty
      expect(Spree::Order.where.not(store: @store)).to be_empty
      expect(Spree::OptionType.where.not(store: @store)).to be_empty
      expect(Spree::Promotion.where.not(store: @store)).to be_empty
      expect(Spree::Import.where.not(store: @store)).to be_empty

      expect(default_store.collections).to be_empty
      expect(default_store.price_lists).to be_empty
      expect(default_store.companies).to be_empty
      expect(default_store.catalogs).to be_empty
      expect(default_store.payment_methods.where(name: 'Credit Card')).to be_empty
      expect(default_store.channels.where(code: 'pos')).to be_empty

      expect(@store.collections).to be_present
      expect(@store.payment_methods.where(name: 'Credit Card')).to exist
      expect(@store.orders.complete.count).to be >= 2
    end
  end

  it 'generates an invoice and a receipt from the business entity' do
    invoices = Spree::Invoice.where(store: @store)

    expect(invoices.pluck(:kind, :source)).to contain_exactly(%w[invoice generated], %w[receipt generated])
    expect(invoices.map(&:issuer).uniq).to eq([@store.default_business_entity])
    expect(invoices.map { |invoice| invoice.file.download }).to all(start_with('%PDF-'))
    expect(@store.default_business_entity.address).to be_present
  end

  it 'assigns imported products a product type' do
    expect(Spree::Product.where(product_type_id: nil)).to be_empty
  end

  describe 'product types' do
    # The seeds add Default and Digital; the sample data adds one type per department.
    let(:sample_product_types) do
      Spree::ProductType.where.not(name: [
        I18n.t('spree.seed.product_types.default'), I18n.t('spree.seed.product_types.digital')
      ])
    end

    it 'creates one type per department rather than a single catch-all' do
      expect(sample_product_types.pluck(:name)).to match_array(
        %w[Bedroom Bath Kitchen Decor Lighting Furniture Fragrance Kids]
      )
    end

    it 'gives every type a custom field schema' do
      sample_product_types.find_each do |product_type|
        expect(product_type.custom_field_definitions).to be_present
        expect(product_type.product_type_custom_field_definitions.required).to be_present
      end
    end

    it 'varies the schema between types' do
      required_keys = lambda do |name|
        Spree::ProductType.find_by(name: name).product_type_custom_field_definitions.required.
          map { |join| join.custom_field_definition.key }
      end

      expect(required_keys.call('Bedroom')).to include('care')
      expect(required_keys.call('Furniture')).to include('details')
      expect(required_keys.call('Furniture')).not_to include('care')
    end

    it 'seeds the color option type and a category onto every type' do
      sample_product_types.find_each do |product_type|
        expect(product_type.option_types.map(&:name)).to eq(['color'])
        expect(product_type.categories).to be_present
      end
    end

    # A required field with no value in the CSV would block the merchant from
    # re-activating that product in the dashboard.
    it 'backs every required field with a value on every product of the type' do
      incomplete = Spree::Product.includes(:product_type, custom_fields: :custom_field_definition).select do |product|
        next false if product.product_type.nil?

        required_ids = product.product_type.product_type_custom_field_definitions.required.
                       map(&:custom_field_definition_id)
        filled_ids = product.custom_fields.select { |custom_field| custom_field.value.present? }.
                     map(&:custom_field_definition_id)
        (required_ids - filled_ids).any?
      end

      expect(incomplete.map(&:name)).to be_empty
    end

    it 'fills the required fields on the imported products' do
      product = Spree::Product.joins(:product_type).find_by(spree_product_types: { name: 'Kitchen' })

      expect(product.custom_fields.map { |custom_field| custom_field.custom_field_definition.key }).
        to include('composition', 'dimensions', 'care')
    end
  end

  it 'imports every row of the product files' do
    expect(Spree::ImportRow.where.not(status: 'completed')).to be_empty
  end

  it 'gives every color a swatch and keeps sizes in order' do
    color, size = %w[color size].map { |name| Spree::OptionType.for_store(@store).find_by(name: name) }

    expect(color.option_values.where(color_code: [nil, ''])).to be_empty
    expect(size.option_values.order(:position).pluck(:label)).to start_with('Washcloth', 'Hand', 'Bath').and end_with('9 x 12 ft')
  end

  it 'prices every variant from the file in dollars, euros and pounds' do
    variant = Spree::Variant.find_by(sku: 'FH-066-OAT')

    expect(%w[USD EUR GBP].map { |currency| variant.amount_in(currency) }).to all(be_positive)
  end

  it 'describes the departments' do
    descriptions = @store.categories.where(parent: nil).map { |category| category.description.to_s }

    expect(descriptions).to be_present.and all(be_present)
  end

  it 'creates variants' do
    expect(Spree::Variant.count).to be > 80
  end

  it 'creates a fully digital product with a downloadable file' do
    product = Spree::Product.find_by(slug: 'the-spree-commerce-handbook')

    expect(product).to be_present
    expect(product.delivery_profile).to be_digital
    expect(product.default_variant.digital_assets.first&.attachment).to be_attached
  end

  it 'creates a gift card sold in three amounts' do
    product = Spree::Product.find_by(slug: 'gift-card')

    expect(product).to be_gift_card
    expect(product.delivery_profile).to be_digital
    expect(product.variants.map { |variant| variant.amount_in('USD') }).to contain_exactly(25, 50, 100)
    expect(product.default_variant.amount_in('USD')).to eq(25)
    expect(product.default_variant.amount_in('EUR')).to eq(25)
    expect(product.variants.map(&:track_inventory)).to all(be(false))
    expect(product.option_types.map(&:label)).to eq(['Amount'])
  end

  it 'creates customers' do
    expect(Spree.customer_class.where.not(email: 'spree@example.com').count).to be > 5
  end

  it 'opens abandoned and active carts, from customers and guests' do
    carts = Spree::Cart.where(store: @store).incomplete

    expect(carts.count).to eq(12)
    expect(carts.where.not(customer_id: nil).count).to eq(6)
    expect(carts.map(&:total_quantity)).to all(be_positive)
    Spree::Current.set(store: @store) do
      expect(carts.map(&:cart_status).tally).to eq('abandoned' => 8, 'active' => 4)
    end
  end

  it 'leaves out a sample cart whose items the store cannot price, rather than keeping it empty' do
    product = euro_product('Kiln Teapot', currency: 'USD')
    product.default_variant.prices.where.not(currency: 'USD').delete_all

    expect { Spree::Current.set(store: euro_store) { load Spree::Core::Engine.root.join('db/sample_data/carts.rb').to_s } }.
      not_to(change { Spree::Cart.where(store: euro_store).count })
  end

  it 'places the sample orders in the currency of a store that does not sell USD' do
    ['Kiln Teapot', 'Alder Washed Linen Duvet Cover'].each do |name|
      euro_product(name, currency: 'EUR').default_variant.update!(track_inventory: false)
    end

    Spree::Current.set(store: euro_store) { load Spree::Core::Engine.root.join('db/sample_data/orders.rb').to_s }

    # The loaded store already took R1001 and R1002, and order numbers are unique across stores.
    expect(euro_store.orders.order(:number).pluck(:number, :currency)).
      to eq([["R1001-#{euro_store.id}", 'EUR'], ["R1002-#{euro_store.id}", 'EUR']])
  end

  it 'reuses the sample orders on a re-run after the store changed its currency' do
    # As if they were placed while the store sold in another currency.
    Spree::Order.where(store: @store, number: %w[R1001 R1002]).update_all(currency: 'GBP')

    expect { Spree::Current.set(store: @store) { load Spree::Core::Engine.root.join('db/sample_data/orders.rb').to_s } }.
      not_to(change { Spree::Order.where(store: @store).count })
  end

  it 'skips the sample orders when the products have no price in the store currency' do
    ['Kiln Teapot', 'Alder Washed Linen Duvet Cover'].each do |name|
      product = euro_product(name, currency: 'USD')
      product.default_variant.prices.where.not(currency: 'USD').delete_all
    end

    expect { Spree::Current.set(store: euro_store) { load Spree::Core::Engine.root.join('db/sample_data/orders.rb').to_s } }.
      not_to(change { Spree::Order.where(store: euro_store).count })
  end

  it 'creates completed orders' do
    expect(Spree::Order.complete.count).to be >= 2
  end

  # Customers may only return shipped goods, so the sample return needs a
  # parcel that has gone out.
  it 'opens a sample return' do
    expect(Spree::Return.where(store: @store).count).to eq(1)
  end

  it 'derives payment and fulfillment statuses for the sample orders' do
    statuses = Spree::Order.complete.pluck(:payment_status, :fulfillment_status).flatten
    expect(statuses).to all(be_present)
  end

  describe 'wholesale demo data' do
    let(:store) { @store }
    let(:wholesale) { store.channels.find_by(code: 'wholesale') }

    it 'gates the wholesale channel' do
      expect(wholesale.resolved_storefront_access).to eq('login_required')
      expect(wholesale.resolved_guest_checkout).to be false
    end

    it 'publishes the catalog to the wholesale channel' do
      expect(wholesale.products.count).to be > 30
    end

    it 'offers the invoice payment method on the wholesale channel only' do
      invoice = store.payment_methods.find_by(name: 'Pay on invoice')
      rule = invoice.payment_method_rules.sole

      expect(invoice).to be_storefront_visible
      expect(rule).to be_a(Spree::PaymentMethodRules::ChannelRule)
      expect(rule.preferred_channel_ids.map(&:to_s)).to eq([wholesale.id.to_s])
    end

    it 'creates an approved wholesale buyer' do
      buyer = Spree.customer_class.find_by(email: 'wholesale@example.com')
      group = store.customer_groups.find_by(name: 'Wholesale')

      expect(buyer).to be_present
      expect(group.customers).to include(buyer)
    end

    it 'creates an active wholesale price list keyed to the group with a case-pack minimum' do
      price_list = store.price_lists.find_by(name: 'Wholesale')

      expect(price_list.status).to eq('active')
      expect(price_list.price_rules.map(&:class)).to include(
        Spree::PriceRules::CustomerGroupRule,
        Spree::PriceRules::VolumeRule
      )
      expect(price_list.match_policy).to eq('all')
      expect(price_list.prices.count).to be > 50

      volume_rule = price_list.price_rules.find { |rule| rule.is_a?(Spree::PriceRules::VolumeRule) }
      expect(volume_rule.preferred_min_quantity).to eq(10)
    end

    it 'seeds wholesale prices for every supported currency' do
      price_list = store.price_lists.find_by(name: 'Wholesale')
      supported = store.supported_currencies_list.map(&:iso_code)
      eligible_variant_ids = Spree::Variant.eligible.where(product_id: store.product_ids).pluck(:id)

      supported.each do |currency|
        expect(price_list.prices.where(currency: currency, min_quantity: 1).pluck(:variant_id)).to match_array(eligible_variant_ids)
      end

      wholesale_price = price_list.prices.where(min_quantity: 1).where.not(amount: nil).first
      expect(wholesale_price).to be_present

      base_price = Spree::Price.find_by(price_list_id: nil, variant_id: wholesale_price.variant_id,
                                        currency: wholesale_price.currency)
      expect(wholesale_price.amount).to eq((base_price.amount * 0.6).round(2))
    end

    it 'loads the example price-list CSV as quantity breaks on the wholesale list' do
      price_list = store.price_lists.find_by(name: 'Wholesale')
      plate = Spree::Variant.find_by(sku: 'FH-045-OAT')

      ladder = price_list.prices.where(variant: plate, currency: 'USD').order(:min_quantity).pluck(:min_quantity, :amount)
      expect(ladder).to eq([[1, 19.2], [12, 17.6], [20, 16]])
      expect(Spree::Imports::PriceListPrices.sample_csv_url).to end_with('/price_list_prices.csv')
    end

    it 'mints a wholesale-bound publishable key' do
      expect(store.api_keys.active.publishable.where(channel: wholesale)).to exist
    end
  end
end
