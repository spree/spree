require 'spec_helper'

RSpec.describe Spree::Checkout::Requirements do
  use_record_fixtures

  after { Spree::Checkout::Registry.reset! }

  let(:store) { @default_store }
  let(:order) { Spree::Order.create!(email: 'buyer@example.com', store: store) }

  subject { described_class.new(order).call }

  describe 'line items requirement' do
    it 'requires line_items when cart is empty' do
      expect(subject).to include(
        a_hash_including(step: 'cart', field: 'line_items')
      )
    end

    it 'does not require line_items when cart has items' do
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt))
      order.reload

      expect(subject).not_to include(
        a_hash_including(step: 'cart', field: 'line_items')
      )
    end
  end

  describe 'email requirement' do
    it 'requires email when not set' do
      order.update_column(:email, nil)
      order.reload

      expect(subject).to include(
        a_hash_including(step: 'address', field: 'email')
      )
    end

    it 'does not require email when set' do
      order.update_column(:email, 'test@example.com')
      order.reload

      expect(subject).not_to include(
        a_hash_including(step: 'address', field: 'email')
      )
    end
  end

  describe 'ship_address requirement' do
    it 'requires ship_address for physical orders without address' do
      allow(order).to receive(:shipping_address_required?).and_return(true)
      order.ship_address = nil

      expect(subject).to include(
        a_hash_including(step: 'address', field: 'ship_address')
      )
    end

    it 'does not require ship_address for digital orders' do
      allow(order).to receive(:shipping_address_required?).and_return(false)

      expect(subject).not_to include(
        a_hash_including(step: 'address', field: 'ship_address')
      )
    end
  end

  describe 'shipping_method requirement' do
    let(:order) { spree_orders(:draft) }

    it 'requires shipping_method when delivery step exists and no shipments have methods' do
      allow(order).to receive(:has_checkout_step?).with('delivery').and_return(true)
      allow(order).to receive(:has_checkout_step?).with('payment').and_return(true)
      allow(order).to receive(:delivery_step_required?).and_return(true)
      order.shipments.destroy_all

      expect(subject).to include(
        a_hash_including(step: 'delivery', field: 'delivery_method')
      )
    end

    it 'reports part of a line in no fulfillment before completion, so the buyer can change it' do
      line_item = order.line_items.first
      line_item.update_column(:quantity, line_item.quantity + 1)

      expect(described_class.new(order.reload).call).to include(
        a_hash_including(step: 'delivery', code: 'delivery_unavailable')
      )
    end

    it 'checks the lines short of a fulfillment together, so more of them cost no more queries' do
      order = spree_orders(:draft_pair)
      with_short_lines = lambda do
        order.line_items.each { |line_item| line_item.update_column(:quantity, line_item.quantity + 1) }
        Spree::Order.find(order.id)
      end
      # Inside the store a request runs in, as without one every stock check looks the default store up.
      query_count = lambda do |cart|
        count = 0
        counter = ->(*, payload) { count += 1 unless payload[:name].to_s.match?(/SCHEMA|TRANSACTION/) || payload[:cached] }
        Spree::Current.set(store: store) do
          # Without the query cache, which the first cart's run would fill for the second's.
          ActiveRecord::Base.uncached do
            ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { described_class.new(cart).call }
          end
        end
        count
      end

      # The store keeps its default channel in memory, so only the first run looks it up.
      query_count.call(with_short_lines.call)
      with_two = query_count.call(with_short_lines.call)
      line_item = Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt))
      order.fulfillments.first.fulfillment_items.create!(order: order, line_item: line_item, variant: line_item.variant, quantity: 1)
      order.reload

      expect(query_count.call(with_short_lines.call)).to eq(with_two)
    end

    it 'completes once every unit of every line is in a fulfillment' do
      expect(described_class.new(order).call(completion: true))
        .not_to include(a_hash_including(code: 'delivery_unavailable'))
    end

    it 'leaves a line short of stock to the stock check' do
      line_item = order.line_items.first
      line_item.update_column(:quantity, line_item.quantity + 1)
      line_item.variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)

      codes = described_class.new(order.reload).call(completion: true).map { |requirement| requirement[:code] }
      expect(codes).to include('out_of_stock')
      expect(codes).not_to include('delivery_unavailable')
    end

    it 'says nothing of delivery before any can be proposed' do
      order.fulfillments.destroy_all

      expect(described_class.new(order.reload).call(completion: true))
        .not_to include(a_hash_including(code: 'delivery_unavailable'))
    end

    it 'does not require shipping_method when no delivery step' do
      allow(order).to receive(:has_checkout_step?).with('delivery').and_return(false)
      allow(order).to receive(:has_checkout_step?).with('payment').and_return(true)

      expect(subject).not_to include(
        a_hash_including(step: 'delivery', field: 'delivery_method')
      )
    end
  end

  describe 'payment requirement' do
    let(:order) { spree_orders(:draft) }

    it 'requires payment when payment is required and no valid payments' do
      allow(order).to receive(:has_checkout_step?).with('delivery').and_return(true)
      allow(order).to receive(:has_checkout_step?).with('payment').and_return(true)
      allow(order).to receive(:payment_required?).and_return(true)

      expect(subject).to include(
        a_hash_including(step: 'payment', field: 'payment')
      )
    end

    it 'does not require payment for free orders' do
      allow(order).to receive(:has_checkout_step?).with('delivery').and_return(true)
      allow(order).to receive(:has_checkout_step?).with('payment').and_return(true)
      allow(order).to receive(:payment_required?).and_return(false)

      expect(subject).not_to include(
        a_hash_including(step: 'payment', field: 'payment')
      )
    end

    it 'keeps asking for payment while one only covers part of the total' do
      create_payment(response_code: 'BGS-1', amount: order.total - 1, order: order)
      order.reload

      expect(subject).to include(
        a_hash_including(step: 'payment', field: 'payment')
      )
    end

    it 'stops asking once payments cover the total' do
      create_payment(response_code: 'BGS-2', amount: order.total, order: order)
      order.reload

      expect(subject).not_to include(
        a_hash_including(step: 'payment', field: 'payment')
      )
    end

    it 'ignores a failed payment when measuring coverage' do
      create_payment(response_code: 'BGS-3', amount: order.total, order: order, status: 'failed')
      order.reload

      expect(subject).to include(
        a_hash_including(step: 'payment', field: 'payment')
      )
    end

    # The cart can grow past an order-total limit after the payment is added.
    it "refuses completion once the cart outgrows the payment method's rules" do
      cart = spree_carts(:filled)
      payment = create_payment(response_code: 'BGS-4', cart: cart, order: nil, amount: cart.total)
      Spree::PaymentMethodRules::OrderTotalRule.create!(
        payment_method: payment.payment_method,
        preferred_max_totals: { 'USD' => cart.total.to_s }
      )
      expect(described_class.new(cart.reload).call(completion: true)).not_to include(
        a_hash_including(code: 'payment_method_unavailable')
      )

      Spree::LineItem.create!(quantity: 1, cart: cart, order: nil, price: 50, variant: spree_variants(:shirt))
      cart.reload.recalculate_totals!

      expect(described_class.new(cart.reload).call(completion: true)).to include(
        a_hash_including(step: 'payment', code: 'payment_method_unavailable')
      )
      expect(described_class.new(cart).call).not_to include(a_hash_including(code: 'payment_method_unavailable'))

      # Money a provider has already taken or reserved stays with the order.
      %w[completed pending].each do |status|
        payment.update_columns(status: status)
        expect(described_class.new(cart.reload).call(completion: true)).not_to include(
          a_hash_including(code: 'payment_method_unavailable')
        )
      end
    end
  end

  describe 'gift card paid with a balance' do
    before do
      gift_card = create_product(
        name: 'Gift Card',
        store: store,
        gift_card: true,
        prices: [{ currency: 'USD', amount: 50 }],
        delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: store, name: 'Digital')
      )
      Spree::LineItem.create!(quantity: 1, price: 50, order: order, variant: gift_card.default_variant)
      order.update_columns(gift_card_id: Spree::GiftCard.create!(amount: 10, store: store).id)
      order.reload
    end

    it 'refuses a cart that buys a gift card with one' do
      expect(subject).to include(a_hash_including(step: 'payment', code: 'gift_card_paid_with_balance'))
    end
  end

  describe 'company activation requirement' do
    let(:customer) { spree_customers(:jane) }
    let(:channel) { Spree::Channel.create!(name: 'Trade', code: 'trade', store: store, preferred_storefront_access: 'company_required') }
    let(:cart) { Spree::Cart.create!(store: store, customer: customer, channel: channel) }

    subject { described_class.new(cart).call(completion: true) }

    it 'refuses completion without a company on a company_required channel' do
      expect(subject).to include(
        a_hash_including(step: 'address', field: 'company', code: 'company_activation_required')
      )
    end

    it 'passes with standing over an active company' do
      company = Spree::Company.create!(name: 'Acme Corp 21', store: store)
      Spree::CompanyMembership.create!(company: company, customer: customer)
      cart.reload

      expect(subject).not_to include(a_hash_including(code: 'company_activation_required'))
    end

    it 'asks a buyer who registered the company to confirm their email' do
      company = Spree::Company.create!(name: 'Acme Corp 25', store: store, registered_by: customer)
      Spree::CompanyMembership.create!(company: company, customer: customer)
      cart.reload

      expect(subject).to include(a_hash_including(step: 'address', field: 'company', code: 'email_confirmation_required'))
      expect(subject.pluck(:code)).not_to include('company_activation_required')
    end

    it 'refuses when the resolved company is not policy-active' do
      company = Spree::Company.create!(name: 'Acme Corp 22', store: store)
      Spree::CompanyMembership.create!(company: company, customer: customer)
      cart.reload

      with_company_activation_policy(inactive: [company]) do
        expect(subject).to include(a_hash_including(code: 'company_activation_required'))
      end
    end

    # Completion-only: the buyer browses and builds the basket freely — the
    # storefront reads the pricing_access code to explain the state.
    it 'stays out of the advisory cart-phase feed' do
      expect(described_class.new(cart).call).
        not_to include(a_hash_including(code: 'company_activation_required'))
    end

    it 'does not gate other postures' do
      ordinary_cart = Spree::Cart.create!(store: store, customer: customer)

      expect(described_class.new(ordinary_cart).call(completion: true)).
        not_to include(a_hash_including(code: 'company_activation_required'))
    end

    # A guest's actionable gate is authentication, not joining a company.
    it 'sends a guest to the sign-in gate, not the company one' do
      guest_cart = Spree::Cart.create!(store: store, customer: nil, channel: channel)

      codes = described_class.new(guest_cart).call(completion: true).pluck(:code)

      expect(codes).to include('guest_checkout_not_allowed')
      expect(codes).not_to include('company_activation_required')
    end

    # An admin keying an order in is exempt — their authority is the
    # credential, not a membership.
    it 'does not gate an order keyed in by staff' do
      staff_order = Spree::Order.create!(email: customer.email, store: store, customer: customer, channel: channel)
      staff_order.update_columns(created_by_id: spree_admin_users(:admin).id)
      staff_order.reload

      expect(described_class.new(staff_order).call(completion: true)).
        not_to include(a_hash_including(code: 'company_activation_required'))
    end

    # One remedy: the cart names a company they can no longer buy for.
    it 'leaves a buyer who lost the named company to company_unavailable' do
      company = Spree::Company.create!(name: 'Acme Corp 40', store: store)
      membership = Spree::CompanyMembership.create!(company: company, customer: customer)
      cart.update!(company: company)
      membership.destroy!
      cart.reload

      codes = subject.pluck(:code)

      expect(codes).to include('company_unavailable')
      expect(codes).not_to include('company_activation_required', 'company_selection_required')
    end

    # Two distinct remediations: a buyer whose standing already covers an
    # active company just has to pick which one the order is for.
    it 'asks a multi-company buyer to choose, not to join one' do
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 23', store: store), customer: customer)
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 24', store: store), customer: customer)
      cart.reload

      codes = subject.pluck(:code)

      expect(codes).to include('company_selection_required')
      expect(codes).not_to include('company_activation_required')
    end
  end

  describe 'po_number requirement' do
    let(:customer) { create_customer(email: 'customer1@example.com', store: store) }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store, po_number_required: true) }

    before do
      Spree::CompanyMembership.create!(company: company, customer: customer)
      order.update_columns(customer_id: customer.id, company_id: company.id)
      order.reload
    end

    it 'asks for the reference when the buyer\'s company demands one' do
      expect(subject).to include(
        a_hash_including(step: 'address', field: 'po_number', code: 'po_number_required')
      )
    end

    it 'stops asking once the buyer supplies it' do
      order.update!(po_number: 'PO-4471')

      expect(subject).not_to include(a_hash_including(field: 'po_number'))
    end

    it 'does not ask when the company does not demand one' do
      company.update!(po_number_required: false)
      order.reload

      expect(subject).not_to include(a_hash_including(field: 'po_number'))
    end

    # Payment is dropped from the steps of a cart that owes nothing, so a
    # requirement naming that step would be one the buyer can never reach.
    it 'reports against a step that survives on a cart owing nothing' do
      cart = Spree::Cart.create!(currency: 'USD', store: store, customer: customer)
      cart.update_column(:company_id, company.id)
      allow(cart).to receive(:payment_required?).and_return(false)

      requirements = described_class.new(cart).call
      po_requirement = requirements.find { |requirement| requirement[:field] == 'po_number' }

      expect(po_requirement).to be_present
      expect(cart.checkout_steps).to include(po_requirement[:step])
    end

    it 'does not ask of staff keying the order in' do
      order.update_columns(created_by_id: spree_admin_users(:admin).id)
      order.reload

      expect(subject).not_to include(a_hash_including(field: 'po_number'))
    end
  end

  describe 'company requirement' do
    let(:customer) { create_customer(email: 'customer2@example.com', store: store) }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 2', store: store) }
    let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: customer) }
    let!(:cart) { Spree::Cart.create!(currency: 'USD', store: store, customer: customer, company: company) }

    it 'asks a buyer removed from the company their cart names to choose again' do
      membership.destroy!

      expect(described_class.new(cart.reload).call).to include(
        a_hash_including(step: 'address', field: 'company', code: 'company_unavailable')
      )
    end

    it 'does not ask while the buyer still belongs to it' do
      expect(described_class.new(cart).call).not_to include(a_hash_including(field: 'company'))
    end
  end

  describe 'custom field requirement' do
    let!(:definition) do
      create_custom_field_definition(
        resource_type: 'Spree::Order',
        store: store,
        namespace: 'checkout',
        key: 'delivery_date',
        label: 'Delivery date',
        storefront_writable: true,
        validations: { required: true }
      )
    end

    it 'asks for a required field shoppers fill in' do
      expect(subject).to include(
        a_hash_including(step: 'payment', field: 'checkout.delivery_date', code: 'custom_field_required', message: 'Delivery date is required')
      )
    end

    it 'stops asking once the field has a value' do
      order.set_custom_field(definition, 'Friday')

      expect(subject).not_to include(a_hash_including(code: 'custom_field_required'))
    end

    it 'does not ask for a field that is optional or admin-only' do
      definition.update!(validations: nil)
      create_custom_field_definition(
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        storefront_visible: false,
        store: store,
        key: 'internal',
        validations: { required: true }
      )

      expect(subject).not_to include(a_hash_including(code: 'custom_field_required'))
    end

    it 'asks of a cart, whose values are held for the order' do
      cart = Spree::Cart.create!(currency: 'USD', store: store)

      expect(described_class.new(cart).call).to include(a_hash_including(field: 'checkout.delivery_date'))

      cart.set_custom_field(definition, 'Friday')
      expect(described_class.new(cart.reload).call).not_to include(a_hash_including(field: 'checkout.delivery_date'))
    end

    it 'reports against a step that survives on a cart owing nothing' do
      cart = Spree::Cart.create!(currency: 'USD', store: store)
      allow(cart).to receive(:payment_required?).and_return(false)

      requirement = described_class.new(cart).call.find { |entry| entry[:code] == 'custom_field_required' }

      expect(cart.checkout_steps).to include(requirement[:step])
    end

    it 'does not ask of staff keying the order in' do
      order.update_columns(created_by_id: spree_admin_users(:admin).id)
      order.reload

      expect(subject).not_to include(a_hash_including(code: 'custom_field_required'))
    end
  end

  describe 'line item custom field requirement' do
    let(:cart) { Spree::Cart.create!(currency: 'USD', store: store) }
    let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
    let(:product) { create_product(sku: 'PRODUCT-1', store: store, product_type: product_type, name: 'Signet ring') }
    let!(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: product.default_variant) }
    let!(:definition) do
      create_custom_field_definition(
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store
      )
    end

    before { product_type.product_type_custom_field_definitions.create!(custom_field_definition: definition, required: true) }

    subject { described_class.new(cart.reload).call }

    it 'names each line that lacks a field its product requires' do
      expect(subject).to include(
        { step: 'cart', field: 'custom.engraving', code: 'custom_field_required', line_item_id: line_item.prefixed_id,
          message: 'Engraving is required for Signet ring' }
      )
    end

    it 'stops asking once the line has a value' do
      line_item.set_custom_field(definition, 'Anna')

      expect(subject).not_to include(a_hash_including(code: 'custom_field_required'))
    end

    it "asks when the field's own rule requires it, though the type does not" do
      product_type.product_type_custom_field_definitions.update_all(required: false)
      definition.update!(validations: { required: true })

      expect(subject).to include(a_hash_including(field: 'custom.engraving', line_item_id: line_item.prefixed_id))
    end

    it 'does not ask for an optional field, or of a product whose type does not list it' do
      product_type.product_type_custom_field_definitions.update_all(required: false)
      Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: spree_variants(:shirt))

      expect(subject).not_to include(a_hash_including(code: 'custom_field_required'))
    end

    it 'does not ask of an order staff key in' do
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: product.default_variant)
      order.update_columns(created_by_id: spree_admin_users(:admin).id)

      expect(described_class.new(order.reload).call).not_to include(a_hash_including(code: 'custom_field_required'))
    end
  end

  describe 'assortment requirement' do
    let(:customer) { create_customer(email: 'customer3@example.com', store: store) }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 3', store: store) }
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store) }
    let(:hidden) { spree_products(:cap).tap { |product| product.update!(name: 'Gravel Bike') } }
    let(:cart) { Spree::Cart.create!(currency: 'USD', store: store, customer: customer) }

    before do
      Spree::CatalogProduct.create!(catalog: catalog, product: spree_products(:belt))
      Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
      Spree::CompanyMembership.create!(company: company, customer: customer)
    end

    # A guest cart claimed after sign-in carries lines no add ever checked
    # against this buyer's catalogs.
    it "names a line outside the buyer's catalogs before completion, and once at it" do
      line_item = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: hidden.default_variant)

      expect(described_class.new(cart.reload).call).to include(
        a_hash_including(step: 'cart', field: 'line_items', code: 'not_orderable', message: include('Gravel Bike'),
                         line_item_id: line_item.prefixed_id)
      )
      expect(described_class.new(cart).call(completion: true).pluck(:code).count('not_orderable')).to eq(1)
    end

    it 'checks every line against the catalogs and quantity rules at the cost of one' do
      catalog.update!(minimum_order_quantity: 5)
      query_count = lambda do
        count = 0
        counter = ->(*, payload) { count += 1 unless payload[:name].to_s.match?(/SCHEMA|TRANSACTION/) || payload[:cached] }
        # Lines come with their products, as when a cart is rendered.
        fresh = Spree::Cart.includes(line_items: { variant: :product }).find(cart.id)
        # Each run resolves the catalogs itself, as a new request does.
        Spree::Current.reset_catalog_memos
        Spree::Current.set(store: store) do
          ActiveRecord::Base.uncached do
            ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { described_class.new(fresh).call }
          end
        end
        count
      end
      Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: spree_products(:belt).default_variant)
      query_count.call
      with_one = query_count.call
      %i[shirt lamp].each do |name|
        product = spree_products(name)
        Spree::CatalogProduct.create!(catalog: catalog, product: product)
        Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: product.default_variant)
      end

      expect(query_count.call).to eq(with_one)
      expect(described_class.new(cart.reload).call.pluck(:code).count('quantity_rule_violated')).to eq(3)
    end

    it 'accepts a line inside them' do
      Spree::CatalogProduct.create!(catalog: catalog, product: hidden)
      Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: hidden.default_variant)

      expect(described_class.new(cart.reload).call(completion: true)).not_to include(a_hash_including(code: 'not_orderable'))
    end

    it 'answers each listed cart for its own buyer, and again after a reload' do
      other_cart = Spree::Cart.create!(currency: 'USD', store: store)
      [cart, other_cart].each { |owner| Spree::LineItem.create!(quantity: 1, price: 10, cart: owner, order: nil, variant: hidden.default_variant) }
      listed = Spree::Cart.where(id: [cart.id, other_cart.id]).preload_associations_lazily.to_a
      refused = -> { listed.select { |entry| described_class.new(entry).call.pluck(:code).include?('not_orderable') } }

      expect(refused.call).to eq([cart])

      Spree::CatalogProduct.create!(catalog: catalog, product: hidden)
      listed.each(&:reload)
      expect(refused.call).to be_empty
    end

    # Each buyer's check reads their own carts' variants, never the whole list's.
    it 'reads the terms and memberships of listed carts for their own buyers only' do
      carts = %i[belt cap shirt].map.with_index do |name, index|
        buyer = create_customer(email: "listed-#{index}@example.com", store: store)
        node = Spree::Company.create!(name: "Listed #{index}", store: store)
        Spree::CompanyMembership.create!(company: node, customer: buyer)
        Spree::CatalogAssignment.create!(catalog: Spree::Catalog.create!(name: node.name, active: true, store: store), assignable: node)
        Array.new(2) do
          Spree::Cart.create!(currency: 'USD', store: store, customer: buyer, company: node).tap do |entry|
            Spree::LineItem.create!(quantity: 1, price: 10, cart: entry, order: nil, variant: spree_products(name).default_variant)
          end
        end
      end
      preloaded = []
      allow_any_instance_of(Spree::Catalogs::ResolveQuantityRules).to receive(:preload).and_wrap_original do |original, ids|
        preloaded << ids.uniq
        original.call(ids)
      end
      listed = Spree::Cart.where(id: carts.flatten.map(&:id)).preload_associations_lazily.to_a

      Spree::Current.set(store: store) { listed.each { |entry| described_class.new(entry).call } }

      expect(preloaded.uniq).to match_array(carts.map { |pair| [pair.first.line_items.first.variant_id] })
      listed.each { |entry| allow(entry).to receive(:resolved_company).and_raise('looked up a listed cart\'s company') }
      expect(listed.first.listed_carts_of_same_buyer).to match_array(carts.find { |pair| pair.include?(listed.first) })
    end

    it 'reports a discontinued line once' do
      hidden.update_column(:discontinue_on, 1.day.ago)
      Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: hidden.default_variant)

      codes = described_class.new(cart.reload).call(completion: true).map { |requirement| requirement[:code] }

      expect(codes).to include('discontinued')
      expect(codes).not_to include('not_orderable')
    end

    it "does not hold back staff's draft order" do
      order.update_columns(customer_id: customer.id)
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: hidden.default_variant)

      expect(described_class.new(order.reload).call(completion: true)).not_to include(a_hash_including(code: 'not_orderable'))
    end
  end

  # Carts::Update refuses a new address outside the market, so this is the
  # cart that came to hold one some other way.
  describe 'ship address outside the market requirement' do
    let(:cart) { Spree::Cart.create!(currency: 'USD', store: store, market: store.default_market) }

    let(:german_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Hauptstrasse',
        city: 'Berlin',
        postal_code: '10115',
        phone: '555-555-0199',
        country_code: 'DE',
        state_code: 'BE'
      )
    end

    it 'names an address the market does not sell to, and holds completion back' do
      cart.update_columns(ship_address_id: german_address.id)

      expect(described_class.new(cart.reload).call).to include(
        a_hash_including(step: 'address', field: 'ship_address', code: 'ship_address_outside_market',
                         message: include('Germany'))
      )
      expect(described_class.new(cart).met?).to be false
    end

    it 'passes an address inside the market' do
      cart.update_columns(ship_address_id: spree_addresses(:home).id)

      expect(described_class.new(cart.reload).call).not_to include(a_hash_including(code: 'ship_address_outside_market'))
    end

    it 'passes a cart with no address yet' do
      expect(described_class.new(cart).call).not_to include(a_hash_including(code: 'ship_address_outside_market'))
    end
  end

  describe 'market availability requirement' do
    let(:europe) { create_market(countries: [Spree::Country.by_iso('FR')], store: store, name: 'Europe') }
    let(:australia) { create_market(countries: [Spree::Country.by_iso('DE')], store: store, name: 'Australia') }
    let(:excluded) { spree_products(:cap).tap { |product| product.update!(name: 'Licensed Kettle') } }
    let(:cart) { Spree::Cart.create!(currency: 'USD', store: store, market: australia) }

    before do
      excluded.update!(market_availability: 'all_except', market_ids: [europe.prefixed_id])
      Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: excluded.default_variant)
    end

    # A market can change with the country after the line was added, so the
    # line is kept and the buyer is told before payment, not only at the end.
    it 'flags the line as soon as the market excludes it' do
      cart.update_columns(market_id: europe.id)

      expect(described_class.new(cart.reload).call).to include(
        a_hash_including(step: 'cart', field: 'line_items', code: 'not_available_in_market',
                         message: include('Licensed Kettle', 'Europe'))
      )
      expect(cart.line_items.count).to eq(1)
    end

    it 'reports it once at completion rather than also as not orderable' do
      cart.update_columns(market_id: europe.id)

      codes = described_class.new(cart.reload).call(completion: true).pluck(:code)

      expect(codes.count('not_available_in_market')).to eq(1)
      expect(codes).not_to include('not_orderable')
    end

    it 'leaves a discontinued line to its own requirement' do
      cart.update_columns(market_id: europe.id)
      excluded.update_column(:discontinue_on, 1.day.ago)

      codes = described_class.new(cart.reload).call(completion: true).pluck(:code)

      expect(codes).to include('discontinued')
      expect(codes).not_to include('not_available_in_market')
    end

    it 'clears once the market includes the product again' do
      expect(described_class.new(cart.reload).call(completion: true)).not_to include(
        a_hash_including(code: 'not_available_in_market')
      )
    end

    # Territory is a distribution right, so staff's orders are bound too.
    it "holds back staff's order in an excluded market" do
      order.update_columns(market_id: europe.id)
      Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: excluded.default_variant)

      expect(described_class.new(order.reload).call).to include(a_hash_including(code: 'not_available_in_market'))
    end
  end

  describe 'fully ready order' do
    let(:order) { spree_orders(:draft) }

    before do
      create_payment(response_code: 'BGS-5', amount: order.total, order: order)
      order.reload
    end

    it 'returns empty array' do
      expect(subject).to eq([])
    end
  end

  describe 'custom registered step' do
    it 'includes requirements from unsatisfied applicable steps' do
      Spree::Checkout::Registry.register_step(
        name: :custom,
        satisfied: ->(_order) { false },
        requirements: ->(_order) { [{ step: 'custom', field: 'custom_field', message: 'Custom required' }] },
        applicable: ->(_order) { true }
      )

      expect(subject).to include(
        a_hash_including(step: 'custom', field: 'custom_field', message: 'Custom required')
      )
    end

    it 'excludes requirements from satisfied steps' do
      Spree::Checkout::Registry.register_step(
        name: :custom,
        satisfied: ->(_order) { true },
        requirements: ->(_order) { [{ step: 'custom', field: 'custom_field', message: 'Custom required' }] }
      )

      expect(subject).not_to include(
        a_hash_including(step: 'custom', field: 'custom_field')
      )
    end

    it 'excludes requirements from non-applicable steps' do
      Spree::Checkout::Registry.register_step(
        name: :custom,
        satisfied: ->(_order) { false },
        requirements: ->(_order) { [{ step: 'custom', field: 'custom_field', message: 'Custom required' }] },
        applicable: ->(_order) { false }
      )

      expect(subject).not_to include(
        a_hash_including(step: 'custom', field: 'custom_field')
      )
    end
  end

  describe 'custom additional requirement' do
    it 'includes unsatisfied applicable requirements' do
      Spree::Checkout::Registry.add_requirement(
        step: :payment,
        field: :po_number,
        satisfied: ->(_order) { false },
        applicable: ->(_order) { true }
      )

      expect(subject).to include(
        a_hash_including(step: 'payment', field: 'po_number', code: 'po_number_required',
                         message: 'A purchase order number is required for this account')
      )
    end

    it 'excludes satisfied requirements' do
      Spree::Checkout::Registry.add_requirement(
        step: :payment,
        field: :po_number,
        satisfied: ->(_order) { true }
      )

      expect(subject).not_to include(
        a_hash_including(step: 'payment', field: 'po_number')
      )
    end

    it 'excludes non-applicable requirements' do
      Spree::Checkout::Registry.add_requirement(
        step: :payment,
        field: :po_number,
        satisfied: ->(_order) { false },
        applicable: ->(_order) { false }
      )

      expect(subject).not_to include(
        a_hash_including(step: 'payment', field: 'po_number')
      )
    end
  end

  describe 'the code and message of a registered requirement' do
    let(:registered) { subject.find { |requirement| requirement[:field] == field } }
    let(:field) { 'checkout.vat_number' }

    def add_requirement(**options)
      Spree::Checkout::Registry.add_requirement(step: :address, field: field, satisfied: ->(_order) { false }, **options)
    end

    def create_vat_number_definition(**attributes)
      create_custom_field_definition(
        resource_type: 'Spree::Order', store: store, namespace: 'checkout', key: 'vat_number', label: 'VAT ID',
        storefront_writable: true, **attributes
      )
    end

    # A plain write under a locale would replace the label in every language.
    def translate_label(definition, label)
      definition.send(:label=, label, locale: :de)
      definition.save!
    end

    # Undone by reloading, as stored translations outlive the example.
    def with_translations(locale, translations)
      I18n.backend.store_translations(locale, spree: { checkout_requirements: translations })
      yield
    ensure
      I18n.reload!
    end

    it 'says the field is required, by its label' do
      create_vat_number_definition
      add_requirement

      expect(registered).to eq(step: 'address', field: field, code: 'checkout.vat_number_required', message: 'VAT ID is required')
    end

    it 'speaks the language of the request' do
      definition = create_vat_number_definition
      translate_label(definition, 'USt-IdNr.')
      add_requirement

      message = I18n.with_locale(:de) { described_class.new(order).call.find { |entry| entry[:field] == field }[:message] }

      expect(message).to eq('USt-IdNr. ist erforderlich')
      expect(registered[:message]).to eq('VAT ID is required')
    end

    it 'reads the translation named after the code' do
      create_vat_number_definition
      add_requirement(code: :vat_number_invalid)

      with_translations(:en, vat_number_invalid: 'Check the country prefix of your %{label}') do
        expect(registered).to include(code: 'vat_number_invalid', message: 'Check the country prefix of your VAT ID')
      end
    end

    it 'reads the translation of the default code' do
      add_requirement

      with_translations(:en, checkout: { vat_number_required: 'Businesses need a VAT number' }) do
        expect(registered[:message]).to eq('Businesses need a VAT number')
      end
    end

    it 'says the field is invalid for a code without a translation' do
      create_vat_number_definition
      add_requirement(code: :vat_number_expired)

      expect(registered).to include(code: 'vat_number_expired', message: 'VAT ID is invalid')
    end

    it 'does not show shoppers the label of a field only staff fill in' do
      create_vat_number_definition(label: 'Fraud check', storefront_writable: false)
      add_requirement

      expect(registered[:message]).to eq('Vat number is required')
    end

    it 'names a field that is no custom field' do
      Spree::Checkout::Registry.add_requirement(step: :address, field: :tax_office, satisfied: ->(_order) { false })

      expect(subject).to include(step: 'address', field: 'tax_office', code: 'tax_office_required', message: 'Tax office is required')
    end

    it 'keeps the whole name of a field that ends in _id' do
      Spree::Checkout::Registry.add_requirement(step: :address, field: :tax_id, satisfied: ->(_order) { false })

      expect(subject).to include(a_hash_including(field: 'tax_id', message: 'Tax id is required'))
    end

    it 'loads the labels of several fields at once, in any language' do
      definitions = [create_vat_number_definition, create_vat_number_definition(key: 'tax_office', label: 'Tax office')]
      definitions.zip(%w[USt-IdNr. Finanzamt]) { |definition, label| translate_label(definition, label) }
      definitions.each do |definition|
        Spree::Checkout::Registry.add_requirement(step: :address, field: definition.full_key, satisfied: ->(_order) { false })
      end

      # The cart reads its required fields once, for the built-in requirement.
      order.required_storefront_writable_custom_field_definitions

      label_queries = []
      counter = ->(*, payload) { label_queries << payload[:sql] if payload[:sql].match?(/\.\* FROM .spree_custom_field_definition/) }
      messages = I18n.with_locale(:de) do
        ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { subject.pluck(:message) }
      end

      expect(messages).to include('USt-IdNr. ist erforderlich', 'Finanzamt ist erforderlich')
      expect(label_queries.size).to eq(2) # the fields and their translations
    end

    it 'does the same for a step' do
      create_vat_number_definition
      Spree::Checkout::Registry.register_step(
        name: :business,
        satisfied: ->(_order) { false },
        requirements: ->(_order) { [{ step: 'business', field: field }] }
      )

      expect(registered).to include(step: 'business', code: 'checkout.vat_number_required', message: 'VAT ID is required')
    end

    it 'keeps showing a message given in code, with a deprecation warning' do
      expect(Spree::Deprecation).to receive(:warn).
        with(/removed in Spree 6\.5.*spree\.checkout_requirements\.checkout\.vat_number_required translation/)
      add_requirement(message: 'VAT number, please')

      expect(registered[:message]).to eq('VAT number, please')
    end
  end

  describe '#met?' do
    it 'returns false when requirements exist' do
      expect(described_class.new(order).met?).to be false
    end

    it 'returns true when all requirements are met' do
      order = spree_orders(:draft)
      create_payment(response_code: 'BGS-6', amount: order.total, order: order)
      order.reload
      expect(described_class.new(order).met?).to be true
    end
  end
end
