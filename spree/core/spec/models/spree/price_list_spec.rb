require 'spec_helper'

describe Spree::PriceList, type: :model do
  use_record_fixtures

  describe 'Validations' do
    it 'requires a name unique within the store' do
      Spree::PriceList.create!(name: 'Trade')

      expect(Spree::PriceList.new(name: 'Trade')).not_to be_valid
      expect(Spree::PriceList.new(name: 'Trade', store: spree_stores(:other))).to be_valid
    end

    context 'date range validation' do
      let(:price_list) { Spree::PriceList.new(name: 'Price List 4', starts_at: 2.days.from_now, ends_at: 1.day.from_now) }

      it 'validates starts_at is before ends_at' do
        expect(price_list).not_to be_valid
        expect(price_list.errors[:ends_at]).to include('must be after starts at')
      end
    end
  end

  # A percentage adjustment makes the list derive prices from base prices
  # (docs/plans/6.0-price-list-automatic-pricing.md).
  describe 'automatic pricing' do
    it 'is off unless a percentage is set' do
      expect(Spree::PriceList.new(name: 'Price List 5')).not_to be_automatic_pricing
      expect(Spree::PriceList.new(name: 'Price List 6', price_adjustment_percentage: -15)).to be_automatic_pricing
    end

    # Zero would derive base × 1.0 — every price stamped with this list's id
    # and not one of them changed.
    it 'treats a zero percentage as no adjustment at all' do
      expect(Spree::PriceList.new(name: 'Price List 7', price_adjustment_percentage: 0)).not_to be_automatic_pricing
    end

    # The column is decimal(6,3); anything larger would be accepted here and
    # fail on the way to the database.
    it 'refuses a markup the column cannot hold' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: @default_store)
      owned = lambda { |pct|
        Spree::PriceList.new(
          name: "Price List #{SecureRandom.hex(3)}",
          store: @default_store,
          catalog: catalog,
          price_adjustment_percentage: pct
        )
      }

      expect(owned.call(1000)).not_to be_valid
      expect(owned.call(999.999)).to be_valid
    end

    it 'turns the percentage into the factor a base price is multiplied by' do
      expect(Spree::PriceList.new(name: 'Price List 9', price_adjustment_percentage: -15).adjustment_factor).to eq(0.85)
      expect(Spree::PriceList.new(name: 'Price List 10', price_adjustment_percentage: 10).adjustment_factor).to eq(1.1)
      expect(Spree::PriceList.new(name: 'Price List 11').adjustment_factor).to be_nil
    end

    # At -100 every derived price is zero; below it the arithmetic goes
    # negative. A markup has no ceiling.
    it 'refuses a discount of 100% or deeper' do
      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: @default_store)
      owned = lambda { |pct|
        Spree::PriceList.new(
          name: "Price List #{SecureRandom.hex(3)}",
          store: @default_store,
          catalog: catalog,
          price_adjustment_percentage: pct
        )
      }

      expect(owned.call(-100)).not_to be_valid
      expect(owned.call(-100.001)).not_to be_valid
      expect(owned.call(-99.999)).to be_valid
      expect(owned.call(500)).to be_valid
    end

    # A percentage has no product scope of its own; the owning catalog's
    # assortment is what gives it one. Standalone, it would put the whole
    # store on sale while the list's own products changed nothing.
    it 'is only valid on a list a catalog owns' do
      expect(Spree::PriceList.new(name: 'Price List 13', price_adjustment_percentage: -15)).not_to be_valid

      catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 3', active: true, store: @default_store)
      expect(Spree::PriceList.new(
               name: 'Price List 14',
               store: @default_store,
               catalog: catalog,
               price_adjustment_percentage: -15
             )).to be_valid
    end
  end

  # Percentage ladders: the column is the quantity-1 value, the tiers are the
  # bands above it (docs/plans/6.0-volume-pricing.md).
  describe 'quantity bands' do
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 4', active: true, store: @default_store) }
    let(:price_list) do
      Spree::PriceList.create!(name: 'Price List 15', store: @default_store, catalog: catalog, price_adjustment_percentage: -5)
    end

    before do
      Spree::PriceAdjustmentTier.create!(price_list: price_list, min_quantity: 10, percentage: -10)
      Spree::PriceAdjustmentTier.create!(price_list: price_list, min_quantity: 50, percentage: -20)
      price_list.reload
    end

    it 'answers the deepest band a quantity reaches' do
      expect(price_list.adjustment_percentage_for(1)).to eq(-5)
      expect(price_list.adjustment_percentage_for(9)).to eq(-5)
      expect(price_list.adjustment_percentage_for(10)).to eq(-10)
      expect(price_list.adjustment_percentage_for(49)).to eq(-10)
      expect(price_list.adjustment_percentage_for(50)).to eq(-20)
    end

    it 'reads the column when asked without a quantity' do
      expect(price_list.adjustment_percentage_for).to eq(-5)
      expect(price_list.adjustment_factor).to eq(0.95)
    end

    it 'turns the band into the factor a base price is multiplied by' do
      expect(price_list.adjustment_factor(50)).to eq(0.80)
    end

    # A list may discount only from a quantity up, with no quantity-1
    # percentage at all.
    context 'with bands but no percentage of its own' do
      before { price_list.update!(price_adjustment_percentage: nil) }

      it 'still prices automatically' do
        expect(price_list).to be_automatic_pricing
      end

      it 'adjusts nothing below the first band' do
        base = Spree::Price.new(variant: spree_variants(:shirt), amount: 100, currency: 'USD')

        expect(price_list.derived_price_from(base, 5)).to be_nil
        expect(price_list.derived_price_from(base, 10).amount).to eq(90)
      end
    end

    # The payload is the whole ladder, so what a merchant sends is what the
    # list ends up holding (docs/plans/6.0-volume-pricing.md).
    describe 'writing the ladder from a flat payload' do
      it 'creates the bands it names' do
        fresh = Spree::PriceList.create!(
          name: 'Price List 5',
          store: @default_store,
          catalog: Spree::Catalog.create!(name: 'Wholesale Catalog 5', active: true, store: @default_store),
          price_adjustment_percentage: -5
        )
        fresh.update!(price_adjustment_tiers: [
                        { min_quantity: 10, percentage: '-10' },
                        { min_quantity: 50, percentage: '-20' }
                      ])

        expect(fresh.reload.price_adjustment_tiers.map { |tier| [tier.min_quantity, tier.percentage.to_i] }).
          to eq([[10, -10], [50, -20]])
      end

      it 'updates a band the payload names again rather than duplicating it' do
        price_list.update!(price_adjustment_tiers: [{ min_quantity: 10, percentage: '-12' }])

        expect(price_list.reload.price_adjustment_tiers.map { |tier| [tier.min_quantity, tier.percentage.to_i] }).
          to eq([[10, -12]])
      end

      it 'removes a band the payload leaves out' do
        price_list.update!(price_adjustment_tiers: [{ min_quantity: 50, percentage: '-20' }])

        expect(price_list.reload.price_adjustment_tiers.map(&:min_quantity)).to eq([50])
      end

      it 'clears the ladder on an empty payload' do
        price_list.update!(price_adjustment_tiers: [])

        expect(price_list.reload.price_adjustment_tiers).to be_empty
      end

      # Coercing with `to_i` would turn a typo into 0 and read it as a band to
      # drop, so one bad row would silently delete the whole ladder.
      it 'refuses a malformed quantity rather than clearing the ladder' do
        expect(price_list.reload.price_adjustment_tiers.map(&:min_quantity)).to eq([10, 50])

        expect(price_list.update(price_adjustment_tiers: [{ min_quantity: 'invalid', percentage: '-10' }])).to be(false)
        expect(price_list.errors.full_messages.join).to match(/quantity/i)
        expect(price_list.reload.price_adjustment_tiers.map(&:min_quantity)).to eq([10, 50])
      end

      # Rails assigns model instances on an association swap; the writer has to
      # fall through to the ordinary setter rather than treat them as rows.
      it 'falls through to the standard writer for model instances' do
        replacement = Spree::PriceAdjustmentTier.new(min_quantity: 30, percentage: -15)
        price_list.update!(price_adjustment_tiers: [replacement])

        expect(price_list.reload.price_adjustment_tiers.map(&:min_quantity)).to eq([30])
      end
    end

    # Bands are the same percentage asked at a quantity, so a standalone list
    # is refused them for the same reason it is refused the column.
    it 'is only valid on a list a catalog owns' do
      standalone = Spree::PriceList.create!(name: 'Price List 17', store: @default_store)
      standalone.price_adjustment_tiers.build(min_quantity: 10, percentage: -10)

      expect(standalone).not_to be_valid
      expect(standalone.errors.messages[:price_adjustment_tiers]).to be_present
    end
  end

  # An owned list is selected by its catalog, which already answered the
  # audience question — so only rules about the purchase itself still have
  # anything to say (docs/plans/6.0-price-list-automatic-pricing.md).
  describe '#contextual_rules_applicable?' do
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 6', active: true, store: @default_store) }
    let(:price_list) do
      Spree::PriceList.create!(
        name: 'Price List 18',
        status: 'active',
        store: @default_store,
        catalog: catalog
      )
    end

    def context_with(quantity:)
      Spree::Pricing::Context.new(currency: 'USD', store: @default_store, quantity: quantity)
    end

    it 'applies when the list carries no rules at all' do
      expect(price_list.contextual_rules_applicable?(context_with(quantity: 1))).to be true
    end

    it 'asks a volume rule about the quantity being bought' do
      Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10)
      price_list.reload

      expect(price_list.contextual_rules_applicable?(context_with(quantity: 10))).to be true
      expect(price_list.contextual_rules_applicable?(context_with(quantity: 9))).to be false
    end

    # Re-asking the audience inside the agreement would let a stale rule
    # switch off a price the catalog assignment already granted.
    it 'ignores audience rules entirely' do
      customer_group = Spree::CustomerGroup.create!(name: 'Customer Group 1', store: @default_store)
      Spree::PriceRules::CustomerGroupRule.create!(price_list: price_list, preferred_customer_group_ids: [customer_group.id])
      price_list.reload

      expect(price_list.contextual_rules_applicable?(context_with(quantity: 1))).to be true
    end

    it 'honours the match policy across contextual rules only' do
      Spree::PriceRules::VolumeRule.create!(price_list: price_list, preferred_min_quantity: 10)
      customer_group = Spree::CustomerGroup.create!(name: 'Customer Group 2', store: @default_store)
      Spree::PriceRules::CustomerGroupRule.create!(price_list: price_list, preferred_customer_group_ids: [customer_group.id])
      price_list.update!(match_policy: 'all')
      price_list.reload

      # The unsatisfied audience rule does not drag the 'all' policy down.
      expect(price_list.contextual_rules_applicable?(context_with(quantity: 10))).to be true
    end
  end

  describe '.contextual?' do
    it 'is true for the volume rule and false for the audience kinds' do
      expect(Spree::PriceRules::VolumeRule).to be_contextual
      expect(Spree::PriceRules::CustomerGroupRule).not_to be_contextual
      expect(Spree::PriceRules::ChannelRule).not_to be_contextual
      expect(Spree::PriceRules::MarketRule).not_to be_contextual
    end
  end

  # The catalog binding: nil = standalone (rule-matched), set = owned by
  # exactly one catalog and reached only through it
  # (docs/plans/6.0-catalog-agreement-rework.md).
  describe 'catalog ownership' do
    let(:store) { @default_store }
    let(:catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 7', active: true, store: store) }

    it 'allows one live list per catalog, releasing the slot on soft delete' do
      owned = Spree::PriceList.create!(name: 'Price List 19', store: store, catalog: catalog)

      expect(Spree::PriceList.new(name: 'Price List 20', store: store, catalog: catalog)).not_to be_valid

      owned.destroy
      expect(Spree::PriceList.new(name: 'Price List 21', store: store, catalog: catalog)).to be_valid
    end

    it 'refuses a catalog from another store' do
      foreign_catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 8', active: true, store: spree_stores(:other))

      expect(Spree::PriceList.new(name: 'Price List 22', store: store, catalog: foreign_catalog)).not_to be_valid
    end

    it 'scopes standalone lists to the ones without an owner' do
      standalone = Spree::PriceList.create!(name: 'Price List 23', store: store)
      owned = Spree::PriceList.create!(name: 'Price List 24', store: store, catalog: catalog)

      expect(described_class.standalone).to include(standalone)
      expect(described_class.standalone).not_to include(owned)
    end

    it 'keeps an owned list out of .for_context whatever the owning catalog status' do
      owned = Spree::PriceList.create!(name: 'Price List 25', status: 'active', store: store, catalog: catalog)
      context = Spree::Pricing::Context.new(store: store, currency: 'USD')

      expect(described_class.for_context(context)).not_to include(owned)

      catalog.update!(active: false)
      expect(described_class.for_context(context)).not_to include(owned)
    end
  end

  describe 'scopes' do
    let(:store) { @default_store }
    let!(:active_price_list) { Spree::PriceList.create!(name: 'Price List 26', status: 'active', store: store) }

    describe '.by_position' do
      let!(:first_list) { Spree::PriceList.create!(name: 'Price List 27', store: store, position: 1) }
      let!(:second_list) { Spree::PriceList.create!(name: 'Price List 28', store: store, position: 2) }

      it 'returns price lists ordered by position ascending' do
        ordered = described_class.by_position.where(store: store).to_a
        first_index = ordered.index(first_list)
        second_index = ordered.index(second_list)
        expect(first_index).to be < second_index
      end
    end

    describe '.for_store' do
      let(:other_store) { spree_stores(:other) }
      let!(:other_store_list) { Spree::PriceList.create!(name: 'Price List 29', store: other_store) }

      it 'returns only price lists for the specified store' do
        expect(described_class.for_store(store)).to include(active_price_list)
        expect(described_class.for_store(store)).not_to include(other_store_list)
      end
    end

    describe '.current' do
      let!(:past_list) { Spree::PriceList.create!(name: 'Price List 30', store: store, ends_at: 1.day.ago) }
      let!(:future_list) { Spree::PriceList.create!(name: 'Price List 31', store: store, starts_at: 1.day.from_now) }
      let!(:current_list) do
        Spree::PriceList.create!(
          name: 'Price List 32',
          store: store,
          starts_at: 1.day.ago,
          ends_at: 1.day.from_now
        )
      end

      it 'returns only price lists within date range' do
        expect(described_class.current).to include(current_list)
        expect(described_class.current).not_to include(past_list, future_list)
      end

      it 'accepts a timezone parameter' do
        expect(described_class.current('America/New_York')).to include(current_list)
      end
    end
  end

  describe '#applicable?' do
    let(:store) { @default_store }
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 33', status: 'active', store: store) }
    let(:variant) { spree_variants(:large_mug) }
    let(:context) { Spree::Pricing::Context.new(variant: variant, currency: 'USD', store: store) }

    context 'when price list is inactive' do
      before { Spree.price_list_deactivate_workflow.call(price_list: price_list) }

      it 'returns false' do
        expect(price_list.applicable?(context)).to be false
      end
    end

    context 'when price list is outside date range' do
      before { price_list.update(starts_at: 1.week.from_now, ends_at: 2.weeks.from_now) }

      it 'returns false' do
        expect(price_list.applicable?(context)).to be false
      end
    end

    context 'with rules and match_policy = all' do
      let!(:passing_rule) { Spree::PriceRules::MarketRule.create!(price_list: price_list) }
      let!(:failing_rule) { Spree::PriceRules::UserRule.create!(price_list: price_list) }

      before do
        price_list.update(match_policy: 'all')
        price_list.price_rules.reload
        allow(price_list.price_rules.first).to receive(:applicable?).and_return(true)
        allow(price_list.price_rules.second).to receive(:applicable?).and_return(false)
      end

      it 'returns false if any rule fails' do
        expect(price_list.applicable?(context)).to be false
      end
    end

    context 'with rules and match_policy = any' do
      let!(:passing_rule) { Spree::PriceRules::MarketRule.create!(price_list: price_list) }
      let!(:failing_rule) { Spree::PriceRules::UserRule.create!(price_list: price_list) }

      before do
        price_list.update(match_policy: 'any')
        price_list.price_rules.reload
        allow(price_list.price_rules.first).to receive(:applicable?).and_return(true)
        allow(price_list.price_rules.second).to receive(:applicable?).and_return(false)
      end

      it 'returns true if any rule passes' do
        expect(price_list.applicable?(context)).to be true
      end
    end
  end

  describe '#add_products' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
    end
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 34', store: store) }
    let(:product1) { spree_products(:shirt) }
    let(:product2) { spree_products(:cap) }

    it 'creates prices for all variants of the given products' do
      expect {
        price_list.add_products([product1.id, product2.id])
      }.to change { price_list.prices.count }.by(6) # 2 products * 3 currencies
    end

    it 'creates prices for all supported currencies' do
      price_list.add_products([product1.id])

      currencies = price_list.prices.where(variant_id: product1.default_variant.id).pluck(:currency)
      expect(currencies).to match_array(%w[USD EUR GBP])
    end

    it 'creates prices with nil amount' do
      price_list.add_products([product1.id])

      expect(price_list.prices.pluck(:amount).uniq).to eq([nil])
    end

    it 'does not create duplicate prices for existing variants' do
      price_list.prices.create!(variant: product1.default_variant, currency: 'USD', amount: nil)

      expect {
        price_list.add_products([product1.id])
      }.to change { price_list.prices.count }.by(2) # Only EUR and GBP, not USD
    end

    it 'touches the price list to bust cache' do
      expect {
        price_list.add_products([product1.id])
      }.to change { price_list.reload.updated_at }
    end

    it 'handles empty product_ids' do
      expect {
        price_list.add_products([])
      }.not_to change { price_list.prices.count }
    end

    it 'handles nil product_ids' do
      expect {
        price_list.add_products(nil)
      }.not_to change { price_list.prices.count }
    end

    context 'with products having multiple variants' do
      let(:product_with_variants) { spree_products(:belt) }
      let!(:variant1) do
        Spree::Variant.create!(
          sku: 'SKU-1',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product_with_variants
        )
      end
      let!(:variant2) do
        Spree::Variant.create!(
          sku: 'SKU-2',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product_with_variants
        )
      end

      it 'creates prices for all eligible variants' do
        eligible_count = Spree::Variant.eligible.where(product_id: product_with_variants.id).count

        expect {
          price_list.add_products([product_with_variants.id])
        }.to change { price_list.prices.count }.by(eligible_count * 3) # variants * 3 currencies
      end
    end

    context 'with non-existent product IDs' do
      it 'handles gracefully without error' do
        expect {
          price_list.add_products([999_999, 999_998])
        }.not_to change { price_list.prices.count }
      end

      it 'creates prices only for existing products' do
        expect {
          price_list.add_products([product1.id, 999_999])
        }.to change { price_list.prices.count }.by(3) # only product1 * 3 currencies
      end
    end

    context 'when price already has amount set' do
      before do
        price_list.prices.create!(variant: product1.default_variant, currency: 'USD', amount: 49.99)
      end

      it 'does not overwrite existing price with amount' do
        price_list.add_products([product1.id])

        price = price_list.prices.find_by(variant_id: product1.default_variant.id, currency: 'USD')
        expect(price.amount).to eq(49.99)
      end
    end

    context 'with deleted variants' do
      let(:product_with_deleted) { spree_products(:belt) }
      let!(:active_variant) do
        Spree::Variant.create!(
          sku: 'SKU-3',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product_with_deleted
        )
      end
      let!(:deleted_variant) do
        Spree::Variant.create!(
          sku: 'SKU-4',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product_with_deleted
        )
      end

      before { deleted_variant.destroy }

      it 'only creates prices for non-deleted variants' do
        eligible_count = Spree::Variant.eligible.where(product_id: product_with_deleted.id).count

        expect {
          price_list.add_products([product_with_deleted.id])
        }.to change { price_list.prices.count }.by(eligible_count * 3)

        expect(price_list.prices.where(variant_id: deleted_variant.id)).to be_empty
      end
    end
  end

  describe '#remove_products' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 2',
        code: 'other-2',
        url: 'other2.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
    end
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 35', store: store) }
    let(:product1) { spree_products(:shirt) }
    let(:product2) { spree_products(:cap) }

    before do
      price_list.add_products([product1.id, product2.id])
    end

    it 'removes all prices for the given products' do
      expect {
        price_list.remove_products([product1.id])
      }.to change { price_list.prices.count }.by(-3) # 1 product * 3 currencies
    end

    it 'does not remove prices for other products' do
      price_list.remove_products([product1.id])

      expect(price_list.prices.joins(:variant).where(spree_variants: { product_id: product2.id }).count).to eq(3)
    end

    it 'handles empty product_ids' do
      expect {
        price_list.remove_products([])
      }.not_to change { price_list.prices.count }
    end

    it 'handles nil product_ids' do
      expect {
        price_list.remove_products(nil)
      }.not_to change { price_list.prices.count }
    end

    it 'removes prices for multiple products at once' do
      expect {
        price_list.remove_products([product1.id, product2.id])
      }.to change { price_list.prices.count }.by(-6) # 2 products * 3 currencies
    end

    it 'enqueues a job to touch variants that lose an amount' do
      price_list.prices.where(variant_id: product1.default_variant.id, currency: 'USD').update_all(amount: 10)

      expect {
        price_list.remove_products([product1.id, product2.id])
      }.to have_enqueued_job(Spree::Variants::TouchJob).with([product1.default_variant.id])
    end

    it 'touches the price list to bust cache' do
      expect {
        price_list.remove_products([product1.id])
      }.to change { price_list.reload.updated_at }
    end

    context 'when re-adding a previously removed product' do
      it 'allows re-adding a product that had prices with amounts set' do
        # Add product and set some prices
        price_list.add_products([product1.id])
        price = price_list.prices.find_by(variant_id: product1.default_variant.id, currency: 'USD')
        price.update!(amount: 19.99)

        # Remove product
        price_list.remove_products([product1.id])

        # Re-add the same product
        expect {
          price_list.add_products([product1.id])
        }.to change { price_list.prices.count }.by(3)

        # New prices should have nil amounts
        expect(price_list.prices.where(variant_id: product1.default_variant.id).pluck(:amount).uniq).to eq([nil])
      end
    end
  end

  describe '#bulk_update_prices' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 3',
        code: 'other-3',
        url: 'other3.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR'
      )
    end
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 36', store: store) }
    let(:product) { spree_products(:shirt) }
    let!(:price1) { Spree::Price.create!(variant: product.default_variant, price_list: price_list, currency: 'USD', amount: nil) }
    let!(:price2) { Spree::Price.create!(variant: product.default_variant, price_list: price_list, currency: 'EUR', amount: nil) }

    it 'updates prices in bulk using upsert_all' do
      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '19.99', compare_at_amount: '29.99' },
        { id: price2.id, variant_id: price2.variant_id, currency: 'EUR', amount: '17.99', compare_at_amount: '' }
      ]

      price_list.bulk_update_prices(prices_attributes)

      price1.reload
      price2.reload
      expect(price1.amount).to eq(BigDecimal('19.99'))
      expect(price1.compare_at_amount).to eq(BigDecimal('29.99'))
      expect(price2.amount).to eq(BigDecimal('17.99'))
      expect(price2.compare_at_amount).to be_nil
    end

    it 'clears compare_at_amount when it equals amount' do
      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '19.99', compare_at_amount: '19.99' }
      ]

      price_list.bulk_update_prices(prices_attributes)

      price1.reload
      expect(price1.amount).to eq(BigDecimal('19.99'))
      expect(price1.compare_at_amount).to be_nil
    end

    it 'clears amount when user removes existing value' do
      price1.update!(amount: BigDecimal('10.00'))

      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '', compare_at_amount: '' }
      ]

      price_list.bulk_update_prices(prices_attributes)

      price1.reload
      expect(price1.amount).to be_nil # cleared
    end

    it 'skips prices where nothing changed' do
      price1.update!(amount: BigDecimal('19.99'), compare_at_amount: BigDecimal('29.99'))

      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '19.99', compare_at_amount: '29.99' }
      ]

      # Should not include this in upsert (no actual change)
      expect(Spree::Price).not_to receive(:upsert_all)

      price_list.bulk_update_prices(prices_attributes)
    end

    it 'updates when only compare_at_amount changed' do
      price1.update!(amount: BigDecimal('19.99'), compare_at_amount: nil)

      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '19.99', compare_at_amount: '29.99' }
      ]

      price_list.bulk_update_prices(prices_attributes)

      price1.reload
      expect(price1.amount).to eq(BigDecimal('19.99'))
      expect(price1.compare_at_amount).to eq(BigDecimal('29.99'))
    end

    it 'enqueues a job to touch affected variants' do
      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '19.99', compare_at_amount: '' }
      ]

      expect {
        price_list.bulk_update_prices(prices_attributes)
      }.to have_enqueued_job(Spree::Variants::TouchJob).with([price1.variant_id])
    end

    it 'returns true for empty attributes' do
      expect(price_list.bulk_update_prices([])).to be true
      expect(price_list.bulk_update_prices(nil)).to be true
    end

    it 'skips entries without id' do
      prices_attributes = [
        { id: price1.id, variant_id: price1.variant_id, currency: 'USD', amount: '19.99' },
        { variant_id: price2.variant_id, currency: 'EUR', amount: '17.99' } # no id
      ]

      price_list.bulk_update_prices(prices_attributes)

      price1.reload
      price2.reload
      expect(price1.amount).to eq(BigDecimal('19.99'))
      expect(price2.amount).to be_nil # not updated
    end
  end
end
