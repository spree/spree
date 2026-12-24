require 'spec_helper'

describe Spree::DeliveryMethodRule, type: :model do
  use_record_fixtures

  it_behaves_like 'type labels'

  let(:store) { @default_store }
  let(:delivery_method) do
    Spree::DeliveryMethod.create!(
      name: 'UPS Ground 1',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
    )
  end
  let(:package) { Spree::Stock::Coordinator.new(spree_orders(:other_draft)).packages.first }

  describe 'validations' do
    it 'rejects unregistered types' do
      rule = Spree::DeliveryMethodRule.new(type: 'Spree::DeliveryMethodRules::ItemTotalRule', delivery_method: delivery_method)
      expect(rule).to be_valid

      rule = Spree::DeliveryMethodRule.new(delivery_method: delivery_method)
      rule.type = 'Kernel'
      expect(rule).not_to be_valid
      expect(rule.errors[:type]).to be_present
    end

    it 'allows one instance of each rule kind per method' do
      Spree::DeliveryMethodRules::ItemTotalRule.create!(delivery_method: delivery_method)
      duplicate = Spree::DeliveryMethodRules::ItemTotalRule.new(delivery_method: delivery_method)

      expect(duplicate).not_to be_valid
    end
  end

  describe Spree::DeliveryMethodRules::ItemTotalRule do
    it 'bounds by item total inclusively and fails open when unconfigured' do
      rule = described_class.new(delivery_method: delivery_method)
      expect(rule.eligible?(package)).to be(true)

      rule.preferred_minimum_amount = package.item_total
      expect(rule.eligible?(package)).to be(true)

      rule.preferred_minimum_amount = package.item_total + 1
      expect(rule.eligible?(package)).to be(false)

      rule.preferred_minimum_amount = nil
      rule.preferred_maximum_amount = package.item_total - 1
      expect(rule.eligible?(package)).to be(false)
    end
  end

  describe Spree::DeliveryMethodRules::ChannelRule do
    let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }
    let(:other_channel) { Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: store) }
    let(:channel_package) do
      order = spree_orders(:draft).tap { |order| order.update!(channel: channel) }
      Spree::Stock::Coordinator.new(order).packages.first
    end

    it 'offers the method only on the listed channels' do
      rule = described_class.new(delivery_method: delivery_method)

      # Unconfigured rules fail open, matching the other rule kinds.
      expect(rule.eligible?(channel_package)).to be(true)

      rule.preferred_channel_ids = [channel.id]
      expect(rule.eligible?(channel_package)).to be(true)

      rule.preferred_channel_ids = [other_channel.id]
      expect(rule.eligible?(channel_package)).to be(false)
    end

    # During checkout the package belongs to a Cart — reading the channel
    # through package.order returned nil and hid every channel-restricted
    # method from the very customers it was meant for.
    it 'matches a cart-owned package by the cart channel' do
      rule = described_class.new(delivery_method: delivery_method)
      rule.preferred_channel_ids = [channel.id]

      cart = spree_carts(:ready_for_delivery).tap { |cart| cart.update!(channel: channel) }

      expect(rule.eligible?(cart.fulfillments.first.to_package)).to be(true)
    end

    it 'hides a channel-restricted method from carts with no channel' do
      rule = described_class.new(delivery_method: delivery_method)
      rule.preferred_channel_ids = [channel.id]

      expect(rule.eligible?(package)).to be(false)
    end

    it 'decodes prefixed ids and rejects channels of another store' do
      rule = described_class.new(delivery_method: delivery_method)
      rule.preferred_channel_ids = [channel.prefixed_id]
      expect(rule.preferred_channel_ids.map(&:to_s)).to eq([channel.id.to_s])

      foreign = Spree::Channel.create!(name: 'Channel 3', code: 'channel-3', store: spree_stores(:other))
      expect { rule.preferred_channel_ids = [foreign.id] }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe Spree::DeliveryMethodRules::WeightRule do
    it 'bounds by package weight' do
      rule = described_class.new(delivery_method: delivery_method)
      expect(rule.eligible?(package)).to be(true)

      rule.preferred_maximum_weight = package.weight - 1
      expect(rule.eligible?(package)).to be(false)
    end
  end

  describe Spree::DeliveryMethodRules::VolumeRule do
    let(:carton) { Spree::PackageType.create!(kind: 'carton', name: 'Carton', length: 100, width: 100, height: 100, dimensions_unit: 'cm') }
    # Two cartons at one cubic meter each.
    let(:freight_package) do
      variant = Spree::Variant.create!(
        product: spree_products(:shirt),
        sku: 'SKU-1',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 6,
        carton_package_type: carton
      )
      order = spree_orders(:empty)
      Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 12)
      Spree::Stock::Coordinator.new(order.reload).packages.first
    end

    # The tiers a merchant configures are ranges over this one number, so the
    # comparison has to be converted volume, never the raw dimension columns:
    # two one-meter cartons are 2 CBM, not 2,000,000.
    # A catalog nobody measured rolls up to zero cubic meters, which is not
    # the same as a small shipment — failing a minimum on it would hide the
    # method with nothing for the merchant to diagnose.
    it 'offers the method when the goods were never measured' do
      unmeasured = spree_variants(:scarf)
      order = spree_orders(:other_empty)
      Spree::LineItem.create!(price: 10, order: order, variant: unmeasured, quantity: 1)
      package = Spree::Stock::Coordinator.new(order.reload).packages.first

      rule = described_class.new(delivery_method: delivery_method, preferred_minimum_volume: 1)

      expect(rule.eligible?(package)).to be(true)
    end

    # One measured SKU among unmeasured ones reports a fraction of the real
    # load; failing a minimum on that hides the method from the wholesale
    # order it exists for.
    it 'offers the method when the measurement is only partial' do
      measured = Spree::Variant.create!(
        product: spree_products(:cap),
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        units_per_carton: 6,
        carton_package_type: carton
      )
      unmeasured = spree_variants(:scarf)
      order = spree_orders(:other_empty)
      Spree::LineItem.create!(price: 10, order: order, variant: measured, quantity: 6)
      Spree::LineItem.create!(price: 10, order: order, variant: unmeasured, quantity: 40)
      package = Spree::Stock::Coordinator.new(order.reload).packages.first

      rule = described_class.new(delivery_method: delivery_method, preferred_minimum_volume: 5)

      expect(package.freight_summary).not_to be_complete
      expect(rule.eligible?(package)).to be(true)
    end

    it 'bounds by the packed volume in cubic meters' do
      rule = described_class.new(delivery_method: delivery_method)
      expect(rule.eligible?(freight_package)).to be(true)

      rule.preferred_minimum_volume = 2
      expect(rule.eligible?(freight_package)).to be(true)

      rule.preferred_minimum_volume = 3
      expect(rule.eligible?(freight_package)).to be(false)

      rule.preferred_minimum_volume = nil
      rule.preferred_maximum_volume = 1
      expect(rule.eligible?(freight_package)).to be(false)
    end
  end

  describe Spree::DeliveryMethodRules::CompanyRule do
    let(:customer) { spree_customers(:jane) }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

    let(:company_package) do
      Spree::CompanyMembership.create!(company: company, customer: customer)
      cart = spree_carts(:ready_for_delivery).tap { |cart| cart.update!(customer: customer, company: company) }
      cart.fulfillments.first.to_package
    end

    # Adding the rule at all is what states a split, so it defaults to the
    # side that needs stating: freight is for company orders.
    it 'is for company orders by default' do
      rule = described_class.new(delivery_method: delivery_method)

      expect(rule.eligible?(company_package)).to be(true)
      expect(rule.eligible?(package)).to be(false)
    end

    it 'hides a parcel method from a company cart when turned off' do
      rule = described_class.new(delivery_method: delivery_method, preferred_company_orders_only: false)

      expect(rule.eligible?(company_package)).to be(false)
      expect(rule.eligible?(package)).to be(true)
    end
  end

  describe Spree::DeliveryMethodRules::ExcludedProductsRule do
    it 'blocks packages containing an excluded product and fails open without products' do
      rule = described_class.create!(delivery_method: delivery_method)
      expect(rule.eligible?(package)).to be(true)

      rule.products << package.contents.first.variant.product
      expect(rule.eligible?(package)).to be(false)
    end

    it 'passes packages containing none of the excluded products' do
      rule = described_class.create!(delivery_method: delivery_method, products: [spree_products(:shirt)])

      expect(rule.eligible?(package)).to be(true)
    end
  end

  # One PATCH saves the method and its conditions together, mirroring
  # Promotion#rules= / PriceList#rules=.
  describe 'Spree::DeliveryMethod#rules=' do
    it 'creates rules alongside a new method in one save' do
      method = Spree::DeliveryMethod.new(name: 'Express', store: store)
      method.rules = [{ type: 'item_total_rule', preferences: { minimum_amount: '50' } }]
      method.save!

      expect(method.delivery_method_rules.reload.sole.preferred_minimum_amount).to eq(50)
    end

    it 'updates, adds and removes rules to match the payload' do
      existing = Spree::DeliveryMethodRules::ItemTotalRule.create!(
        delivery_method: delivery_method, preferences: { minimum_amount: 10 }
      )

      delivery_method.rules = [
        { id: existing.prefixed_id, type: 'item_total_rule', preferences: { minimum_amount: '99' } },
        { type: 'weight_rule', preferences: { maximum_weight: '5' } }
      ]
      delivery_method.save!

      expect(delivery_method.delivery_method_rules.reload.size).to eq(2)
      expect(existing.reload.preferred_minimum_amount).to eq(99)

      delivery_method.rules = []
      delivery_method.save!

      expect(delivery_method.delivery_method_rules.reload).to be_empty
    end

    it 'assigns products on a brand-new association-backed rule' do
      product = spree_products(:shirt)
      method = Spree::DeliveryMethod.new(name: 'Express', store: store)
      method.rules = [{ type: 'excluded_products_rule', product_ids: [product.id] }]
      method.save!

      expect(method.delivery_method_rules.reload.sole.products).to eq([product])
    end
  end

  describe 'Estimator enforcement' do
    let(:order) { spree_orders(:draft).tap { |order| order.update!(ship_address: spree_addresses(:home)) } }

    it 'drops ineligible methods from rate estimation' do
      fulfillment = order.fulfillments.first || begin
        order.rebuild_fulfillments!
        order.fulfillments.first
      end
      method = fulfillment.refresh_rates.map(&:delivery_method).first
      expect(method).to be_present

      method.delivery_method_rules.create!(
        type: 'Spree::DeliveryMethodRules::ItemTotalRule',
        preferences: { minimum_amount: 1_000_000 }
      )

      expect(fulfillment.reload.refresh_rates.map(&:delivery_method_id)).not_to include(method.id)
    end

    it 'keeps methods whose rules pass' do
      order.rebuild_fulfillments! if order.fulfillments.none?
      fulfillment = order.fulfillments.first
      method = fulfillment.refresh_rates.map(&:delivery_method).first

      method.delivery_method_rules.create!(
        type: 'Spree::DeliveryMethodRules::ItemTotalRule',
        preferences: { minimum_amount: 1 }
      )

      expect(fulfillment.reload.refresh_rates.map(&:delivery_method_id)).to include(method.id)
    end

    it 'ignores inactive rules' do
      order.rebuild_fulfillments! if order.fulfillments.none?
      fulfillment = order.fulfillments.first
      method = fulfillment.refresh_rates.map(&:delivery_method).first

      method.delivery_method_rules.create!(
        type: 'Spree::DeliveryMethodRules::ItemTotalRule',
        active: false,
        preferences: { minimum_amount: 1_000_000 }
      )

      expect(fulfillment.reload.refresh_rates.map(&:delivery_method_id)).to include(method.id)
    end
  end

  describe 'spree:migrate_calculator_bounds_to_delivery_method_rules' do
    before(:all) do
      Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
      load Spree::Core::Engine.root.join('lib', 'tasks', 'delivery_method_rules_migration.rake')
    end

    it 'converts FlatRate bounds into rules and clears the preferences' do
      calculator = delivery_method.calculator
      expect(calculator).to be_a(Spree::Calculator::Shipping::FlatRate)
      calculator.update_columns(preferences: calculator.preferences.merge(minimum_item_total: 25, maximum_weight: 10))

      task = Rake::Task['spree:migrate_calculator_bounds_to_delivery_method_rules']
      task.reenable
      task.invoke

      rules = delivery_method.delivery_method_rules.reload
      item_rule = rules.detect { |rule| rule.is_a?(Spree::DeliveryMethodRules::ItemTotalRule) }
      weight_rule = rules.detect { |rule| rule.is_a?(Spree::DeliveryMethodRules::WeightRule) }

      expect(item_rule.preferred_minimum_amount).to eq(25)
      expect(weight_rule.preferred_maximum_weight).to eq(10)
      expect(calculator.reload.preferences[:minimum_item_total]).to be_nil
    end
  end
end
