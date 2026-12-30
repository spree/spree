require 'spec_helper'

RSpec.describe Spree::PriceBreak do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }
  let(:company) { Spree::Company.create!(name: 'Acme Corp', store: store) }
  let(:variant) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }
  let(:context) do
    Spree::Pricing::Context.new(variant: variant, currency: 'USD', store: store, user: customer, company: company)
  end

  before do
    Spree::CompanyMembership.create!(company: company, customer: customer)
    Spree::Current.store = store
    Spree::Current.reset_catalog_memos
  end

  def create_agreement(name, **price_list_attributes)
    catalog = Spree::Catalog.create!(name: name, active: true, store: store)
    Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
    Spree::PriceList.create!(name: name, status: 'active', store: store, catalog: catalog, **price_list_attributes)
  end

  def price_ladder(price_list, amounts)
    amounts.each do |min_quantity, amount|
      Spree::Price.create!(variant: variant, currency: 'USD', price_list: price_list, min_quantity: min_quantity, amount: amount)
    end
  end

  def breaks
    Spree::Current.reset_catalog_memos
    variant.reload
    described_class.for_context(context).map { |price_break| [price_break.min_quantity, price_break.amount] }
  end

  # What a line of that quantity is charged in this buyer's cart.
  def cart_price(quantity)
    cart = spree_carts(:empty)
    cart.update!(customer: customer, company: company)
    line_item = Spree::Carts::PriceItems.probe(cart: cart, variant: variant, quantity: quantity)
    Spree::Carts::PriceItems.new.call(cart: cart, line_items: [line_item]).value.first.last.amount
  end

  # The step's own price at its first quantity, and the price before it one
  # unit earlier.
  def expect_cart_to_charge(ladder)
    previous = cart_price(1)
    ladder.each do |min_quantity, amount|
      expect(cart_price(min_quantity - 1)).to eq(previous)
      expect(cart_price(min_quantity)).to eq(amount)
      previous = amount
    end
  end

  it 'returns the rungs above one unit of a fixed ladder' do
    price_ladder(create_agreement('Wholesale'), 48 => 16, 1 => 19, 24 => 18)

    expect(breaks).to eq([[24, 18], [48, 16]])
    expect_cart_to_charge(breaks)
  end

  it 'returns the first rung of a ladder that starts above one unit' do
    price_ladder(create_agreement('Wholesale'), 24 => 18)

    expect(breaks).to eq([[24, 18]])
    expect_cart_to_charge(breaks)
  end

  it 'prices percentage bands off the base price' do
    price_list = create_agreement('Wholesale', price_adjustment_percentage: -5)
    price_list.price_adjustment_tiers.create!(min_quantity: 10, percentage: -10)
    price_list.price_adjustment_tiers.create!(min_quantity: 50, percentage: -20)

    expect(breaks).to eq([[10, 18], [50, 16]])
    expect_cart_to_charge(breaks)
  end

  it 'leaves out bands of a list whose ladder prices the variant' do
    price_list = create_agreement('Wholesale')
    price_list.price_adjustment_tiers.create!(min_quantity: 10, percentage: -10)
    price_ladder(price_list, 24 => 15)

    expect(breaks).to eq([[24, 15]])
    expect_cart_to_charge(breaks)
  end

  # The bill really does rise past the maximum, so the step is not hidden.
  it 'returns both ends of a list that applies between two quantities' do
    price_list = Spree::PriceList.create!(name: 'Volume', status: 'active', store: store)
    Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10, preferred_max_quantity: 20)
    price_ladder(price_list, 1 => 15)

    expect(breaks).to eq([[10, 15], [21, 20]])
    expect_cart_to_charge(breaks)
  end

  it 'has no steps when the variant stops having a price above some quantity' do
    price_list = Spree::PriceList.create!(name: 'Volume', status: 'active', store: store)
    Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10, preferred_max_quantity: 20)
    price_ladder(price_list, 1 => 15)
    variant.prices.base_prices.delete_all

    expect(breaks).to be_empty
  end

  it 'takes the cheaper of two catalogs at each step' do
    price_ladder(create_agreement('Wholesale'), 1 => 19, 24 => 18, 48 => 14)
    price_ladder(create_agreement('Seasonal'), 1 => 20, 12 => 17, 60 => 16)

    expect(breaks).to eq([[12, 17], [48, 14]])
    expect_cart_to_charge(breaks)
  end

  it 'ignores lists meant for another audience' do
    price_list = Spree::PriceList.create!(name: 'VIP', status: 'active', store: store)
    Spree::PriceRules::UserRule.create!(price_list: price_list, preferred_user_ids: [spree_customers(:sam).id])
    Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10)
    price_ladder(price_list, 1 => 5)

    expect(price_list.applicable_at_any_quantity?(context)).to be(false)
    expect(breaks).to be_empty
  end

  it 'keeps a list any of whose rules is enough when one reads the quantity' do
    price_list = Spree::PriceList.create!(name: 'VIP', status: 'active', store: store, match_policy: 'any')
    Spree::PriceRules::UserRule.create!(price_list: price_list, preferred_user_ids: [spree_customers(:sam).id])
    Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10)
    price_ladder(price_list, 1 => 5)

    expect(breaks).to eq([[10, 5]])
    expect_cart_to_charge(breaks)
  end

  it 'keeps a list whose rule names quantities without being contextual' do
    price_list = Spree::PriceList.create!(name: 'Pallet', status: 'active', store: store)
    Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10)
    price_ladder(price_list, 1 => 15)
    allow(Spree::PriceRules::VolumeRule).to receive(:contextual?).and_return(false)

    expect(breaks).to eq([[10, 15]])
    expect_cart_to_charge(breaks)
  end

  it 'has no steps for a gift card, which is sold at face value' do
    price_ladder(create_agreement('Wholesale'), 24 => 18)
    variant.product.update_column(:gift_card, true)

    expect(breaks).to be_empty
  end

  context 'with an external provider' do
    let(:provider_class) do
      Class.new(Spree::PricingProvider::Base) do
        class << self
          attr_accessor :quantities, :fails_from, :calls
        end
        self.quantities = []
        self.calls = 0

        def self.key = 'contract'

        def break_quantities(context) = self.class.quantities || super

        def price_for(context)
          self.class.calls += 1
          raise Timeout::Error if self.class.fails_from && context.quantity >= self.class.fails_from

          Spree::Price.new(currency: context.currency, amount: context.quantity >= 24 ? 4 : 5)
        end
      end
    end

    before do
      Spree.pricing_providers << provider_class
      stub_store_preferences(store, pricing_provider: 'contract', pricing_provider_failure_policy: 'fallback')
      price_ladder(create_agreement('Wholesale'), 24 => 18)
    end

    after { Spree.pricing_providers.delete(provider_class) }

    it 'asks the provider for no prices until it names quantities' do
      provider_class.quantities = nil

      expect(breaks).to be_empty
      expect(provider_class.calls).to eq(0)
    end

    it 'returns the steps of the quantities it names' do
      provider_class.quantities = [48, 24]

      expect(breaks).to eq([[24, 4]])
    end

    it "keeps Spree's steps below the quantity the provider answers from" do
      provider_class.quantities = [48]
      provider_class.define_method(:handles?) { |context| context.quantity.nil? || context.quantity >= 48 }

      steps = described_class.for_context(context.with_quantity(1))
      expect(steps.map { |step| [step.min_quantity, step.amount] }).to eq([[24, 18], [48, 4]])
    end

    it "is not asked for Spree's quantities when it answers every one" do
      provider_class.quantities = [48]

      expect(breaks).to eq([[48, 4]])
      expect(provider_class.calls).to eq(2)
    end

    it 'never mixes its prices with the ones Spree falls back to' do
      provider_class.quantities = [24, 48]
      provider_class.fails_from = 48

      expect(breaks).to be_empty
    end

    it 'has no steps when the provider cannot name its quantities' do
      allow_any_instance_of(provider_class).to receive(:break_quantities).and_raise(Timeout::Error)

      expect(breaks).to be_empty
    end
  end
end
