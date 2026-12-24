require 'spec_helper'

# The product side of the shared catalog: what a product leads with when
# several sellers list it, and the write that used to delete their variants.
# docs/plans/6.0-multi-vendor-marketplace.md, Decision 11.
describe Spree::Product, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:other_seller) { spree_sellers(:lakeside) }

  describe 'nested variants on a master product' do
    let(:product) { spree_products(:shirt) }
    let!(:mine) do
      Spree::Variant.create!(
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: seller,
        sku: 'MINE-1'
      )
    end
    let!(:theirs) do
      Spree::Variant.create!(
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: other_seller,
        sku: 'THEIRS-1'
      )
    end

    # This is the operator's write path, and the operator sees and writes
    # every seller's variants on a master. There is no seller-narrowing here
    # on purpose; a seller's own writes go through the seller branch, which
    # scope-fetches at the controller (Decision 10).
    it 'lets the operator edit and remove any seller\'s variant' do
      Spree.product_update_workflow.call(
        product: product, attributes: { variants: [{ id: mine.prefixed_id, sku: 'MINE-2' }] }
      )

      expect(mine.reload.sku).to eq('MINE-2')
      expect(product.variants.reload).not_to include(theirs)
    end
  end

  describe '#default_variant' do
    let(:product) { spree_products(:shirt) }

    it 'prefers the operator\'s own listing over a seller\'s' do
      product.variants.destroy_all
      Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, seller: seller, sku: 'SELLER-1')
      ours = Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'OURS-1')

      product.reload.send(:set_default_variant)
      product.update_column(:default_variant_id, nil)
      product.send(:set_default_variant)

      expect(product.reload.default_variant).to eq(ours)
    end

    it 'falls back to a seller\'s listing when the operator sells none' do
      product.variants.destroy_all
      theirs = Spree::Variant.create!(
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: seller,
        sku: 'SELLER-1'
      )

      product.update_column(:default_variant_id, nil)
      product.reload.send(:set_default_variant)

      expect(product.reload.default_variant).to eq(theirs)
    end
  end

  describe '#buy_box_variant' do
    let(:product) { spree_products(:shirt) }

    before { product.variants.destroy_all }

    it 'leads with the operator\'s own listing over a cheaper seller' do
      Spree::Variant.create!(product: product, seller: seller, sku: 'S-1', prices: [{ currency: 'USD', amount: 5 }])
      ours = Spree::Variant.create!(product: product, sku: 'O-1', prices: [{ currency: 'USD', amount: 9 }])

      expect(product.reload.buy_box_variant).to eq(ours)
    end

    it 'picks the cheapest among sellers' do
      Spree::Variant.create!(product: product, seller: seller, sku: 'S-1', prices: [{ currency: 'USD', amount: 20 }])
      cheap = Spree::Variant.create!(
        product: product,
        seller: other_seller,
        sku: 'S-2',
        prices: [{ currency: 'USD', amount: 12 }]
      )

      expect(product.reload.buy_box_variant).to eq(cheap)
    end

    it 'skips a seller who is suspended' do
      suspended = Spree::Seller.create!(name: 'Seller 1', status: 'suspended', store: store)
      Spree::Variant.create!(product: product, seller: suspended, sku: 'S-1', prices: [{ currency: 'USD', amount: 5 }])
      available = Spree::Variant.create!(product: product, seller: seller, sku: 'S-2', prices: [{ currency: 'USD', amount: 30 }])

      expect(product.reload.buy_box_variant).to eq(available)
    end

    it 'skips a seller who is away on holiday' do
      away = Spree::Seller.create!(name: 'Seller 2', status: 'approved', holiday_mode_until: 2.weeks.from_now, store: store)
      Spree::Variant.create!(product: product, seller: away, sku: 'S-1', prices: [{ currency: 'USD', amount: 5 }])
      available = Spree::Variant.create!(product: product, seller: seller, sku: 'S-2', prices: [{ currency: 'USD', amount: 30 }])

      expect(product.reload.buy_box_variant).to eq(available)
    end

    it 'still names a variant when nothing is buyable, so the page has a price' do
      out_of_stock = Spree::Variant.create!(
        product: product,
        seller: seller,
        sku: 'S-1',
        prices: [{ currency: 'USD', amount: 5 }]
      )
      out_of_stock.stock_levels.update_all(count_on_hand: 0, backorderable: false)

      expect(product.reload.buy_box_variant).to eq(out_of_stock)
    end

    it 'answers per option combination, so used and new have their own winners' do
      condition = Spree::OptionType.create!(name: 'condition', label: 'Condition')
      used = Spree::OptionValue.create!(option_type: condition, name: 'used', label: 'Used')
      new_value = Spree::OptionValue.create!(option_type: condition, name: 'new', label: 'New')

      used_variant = Spree::Variant.create!(
        product: product,
        seller: seller,
        sku: 'U-1',
        prices: [{ currency: 'USD', amount: 4 }],
        option_values: [used]
      )
      new_variant = Spree::Variant.create!(
        product: product,
        sku: 'N-1',
        prices: [{ currency: 'USD', amount: 40 }],
        option_values: [new_value]
      )

      expect(product.reload.buy_box_variant(option_value_ids: [used.id])).to eq(used_variant)
      expect(product.reload.buy_box_variant(option_value_ids: [new_value.id])).to eq(new_variant)
    end
  end

  describe '#first_available_variant' do
    let(:product) { spree_products(:shirt) }

    before { product.variants.destroy_all }

    it 'skips a seller who is not selling today' do
      away = Spree::Seller.create!(name: 'Seller 3', status: 'approved', holiday_mode_until: 2.weeks.from_now, store: store)
      Spree::Variant.create!(product: product, seller: away, sku: 'S-1', prices: [{ currency: 'USD', amount: 5 }])
      available = Spree::Variant.create!(product: product, seller: seller, sku: 'S-2', prices: [{ currency: 'USD', amount: 30 }])

      expect(product.reload.first_available_variant('USD')).to eq(available)
    end
  end

  describe 'availability is about the shelf, not the currency' do
    let(:product) { spree_products(:shirt) }

    before { product.variants.destroy_all }

    it 'is in stock through a variant priced only in another currency' do
      empty = Spree::Variant.create!(product: product, sku: 'A-1', prices: [{ currency: 'USD', amount: 10 }])
      empty.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      stocked = Spree::Variant.create!(product: product, sku: 'B-1')
      stocked.set_price('EUR', 9)
      stocked.stock_levels.update_all(count_on_hand: 5)

      Spree::Current.currency = 'USD'
      expect(product.reload).to be_in_stock
      expect(product).to be_purchasable
    end

    it 'is not purchasable through a suspended seller alone, even when nothing else is priced' do
      suspended = Spree::Seller.create!(name: 'Seller 4', status: 'suspended', store: store)
      Spree::Variant.create!(product: product, seller: suspended, sku: 'S-1')

      expect(product.reload).not_to be_purchasable
      expect(product).not_to be_in_stock
    end
  end

  describe 'rollups follow the buy box' do
    let(:product) { spree_products(:shirt) }

    before { product.variants.destroy_all }

    it 'is not purchasable because a suspended seller happens to hold stock' do
      suspended = Spree::Seller.create!(name: 'Seller 5', status: 'suspended', store: store)
      Spree::Variant.create!(product: product, seller: suspended, sku: 'S-1', prices: [{ currency: 'USD', amount: 5 }])
      ours = Spree::Variant.create!(product: product, sku: 'O-1', prices: [{ currency: 'USD', amount: 5 }])
      ours.stock_levels.update_all(count_on_hand: 0, backorderable: false)

      expect(product.reload).not_to be_purchasable
    end
  end
end
