require 'spec_helper'

describe Spree::Products::SelectBuyBox do
  use_record_fixtures

  subject(:winner) { described_class.call(product: product.reload, currency: 'USD').value }

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:other_seller) { spree_sellers(:lakeside) }
  let(:product) { spree_products(:shirt) }

  before { product.variants.destroy_all }

  it 'returns nothing for a product with no variants' do
    expect(winner).to be_nil
  end

  it 'returns the only variant there is' do
    only = Spree::Variant.create!(product: product, sku: 'O-1', prices: [{ currency: 'USD', amount: 10 }])

    expect(winner).to eq(only)
  end

  it 'ranks first-party ahead of a cheaper seller' do
    Spree::Variant.create!(product: product, seller: seller, sku: 'S-1', prices: [{ currency: 'USD', amount: 1 }])
    ours = Spree::Variant.create!(product: product, sku: 'O-1', prices: [{ currency: 'USD', amount: 100 }])

    expect(winner).to eq(ours)
  end

  it 'ranks sellers by price among themselves' do
    Spree::Variant.create!(product: product, seller: seller, sku: 'S-1', prices: [{ currency: 'USD', amount: 30 }])
    cheaper = Spree::Variant.create!(
      product: product,
      seller: other_seller,
      sku: 'S-2',
      prices: [{ currency: 'USD', amount: 20 }]
    )

    expect(winner).to eq(cheaper)
  end

  it 'passes over an out-of-stock variant for one that can be bought' do
    empty = Spree::Variant.create!(product: product, seller: seller, sku: 'S-1', prices: [{ currency: 'USD', amount: 5 }])
    empty.stock_levels.update_all(count_on_hand: 0, backorderable: false)
    available = Spree::Variant.create!(
      product: product,
      seller: other_seller,
      sku: 'S-2',
      prices: [{ currency: 'USD', amount: 50 }]
    )

    expect(winner).to eq(available)
  end

  it 'passes over a variant with no price in the currency' do
    Spree::Variant.create!(product: product, seller: seller, sku: 'S-1')
    priced = Spree::Variant.create!(product: product, seller: other_seller, sku: 'S-2', prices: [{ currency: 'USD', amount: 50 }])

    expect(winner).to eq(priced)
  end

  it 'passes over a seller who is not selling today' do
    [Spree::Seller.create!(name: 'Seller 1', status: 'suspended', store: store), Spree::Seller.create!(name: 'Seller 2', status: 'onboarding',
                                                                                                       store: store),
     Spree::Seller.create!(
       name: 'Seller 3',
       status: 'approved',
       holiday_mode_until: 2.weeks.from_now,
       store: store
     )].each_with_index do |unavailable, index|
      Spree::Variant.create!(product: product, seller: unavailable, sku: "X-#{index}", prices: [{ currency: 'USD', amount: 1 }])
    end
    available = Spree::Variant.create!(product: product, seller: seller, sku: 'S-9', prices: [{ currency: 'USD', amount: 90 }])

    expect(winner).to eq(available)
  end

  # The out-of-stock fallback still refuses to lead with a seller who is not
  # selling — otherwise a suspended seller's row could make the product read
  # as purchasable.
  it 'prefers an active seller\'s unbuyable variant over a suspended seller\'s' do
    suspended = Spree::Seller.create!(name: 'Seller 4', status: 'suspended', store: store)
    Spree::Variant.create!(product: product, seller: suspended, sku: 'X-1', prices: [{ currency: 'USD', amount: 1 }])
    active_empty = Spree::Variant.create!(product: product, seller: seller, sku: 'S-1', prices: [{ currency: 'USD', amount: 50 }])
    active_empty.stock_levels.update_all(count_on_hand: 0, backorderable: false)

    expect(winner).to eq(active_empty)
  end

  it 'still names a variant when nothing at all is buyable' do
    only = Spree::Variant.create!(
      product: product,
      seller: Spree::Seller.create!(name: 'Seller 5', status: 'suspended', store: store),
      sku: 'S-1',
      prices: [{ currency: 'USD', amount: 5 }]
    )

    expect(winner).to eq(only)
  end

  describe 'option combinations' do
    let(:condition) { Spree::OptionType.create!(name: 'condition', label: 'Condition') }
    let(:used) { Spree::OptionValue.create!(option_type: condition, name: 'used', label: 'Used') }
    let(:new_value) { Spree::OptionValue.create!(option_type: condition, name: 'new', label: 'New') }

    it 'gives each condition its own winner' do
      used_cheap = Spree::Variant.create!(
        product: product,
        seller: seller,
        sku: 'U-1',
        prices: [{ currency: 'USD', amount: 4 }],
        option_values: [used]
      )
      Spree::Variant.create!(
        product: product,
        seller: other_seller,
        sku: 'U-2',
        prices: [{ currency: 'USD', amount: 9 }],
        option_values: [used]
      )
      new_one = Spree::Variant.create!(
        product: product,
        sku: 'N-1',
        prices: [{ currency: 'USD', amount: 40 }],
        option_values: [new_value]
      )

      expect(described_class.call(product: product.reload, currency: 'USD', option_value_ids: [used.id]).value).
        to eq(used_cheap)
      expect(described_class.call(product: product.reload, currency: 'USD', option_value_ids: [new_value.id]).value).
        to eq(new_one)
    end

    it 'returns nothing when no variant carries the combination' do
      Spree::Variant.create!(product: product, sku: 'N-1', prices: [{ currency: 'USD', amount: 40 }], option_values: [new_value])

      expect(described_class.call(product: product.reload, currency: 'USD', option_value_ids: [used.id]).value).to be_nil
    end
  end

  it 'is swappable' do
    expect(Spree::Dependencies.product_buy_box_service).to eq('Spree::Products::SelectBuyBox')
  end
end
