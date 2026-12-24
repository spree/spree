require 'spec_helper'

RSpec.describe Spree::CommissionRate, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  def create_flat_fee(**attributes)
    Spree::CommissionRate.create!(name: 'Flat fee', kind: 'fixed', value: 0, store: store, **attributes)
  end

  describe 'validations' do
    # A flat fee is an amount, so it says which currency through its per-currency
    # rows. A percentage is a ratio and needs no currency at all.
    it 'requires an amount somewhere on a fixed rate but not on a percentage' do
      expect(Spree::CommissionRate.new(name: 'Commission rate 1', value: 10, kind: 'fixed')).not_to be_valid
      expect(Spree::CommissionRate.new(name: 'Commission rate 2', value: 10, kind: 'percentage')).to be_valid
    end

    # The override takes precedence over the store default, so it needs the
    # same bound: it is multiplied straight into what a seller is charged.
    it 'refuses a commission tax rate above one' do
      expect(Spree::CommissionRate.new(
               name: 'Commission rate 3',
               kind: 'percentage',
               value: 10,
               commission_tax_rate: 21
             )).not_to be_valid
      expect(Spree::CommissionRate.new(
               name: 'Commission rate 4',
               kind: 'percentage',
               value: 10,
               commission_tax_rate: 0.21
             )).to be_valid
    end

    it 'refuses a percentage above one hundred' do
      expect(Spree::CommissionRate.new(name: 'Commission rate 5', kind: 'percentage', value: 150)).not_to be_valid
      expect(Spree::CommissionRate.new(name: 'Commission rate 6', kind: 'percentage', value: 100)).to be_valid
    end

    it 'rejects a cap below the floor' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 7', kind: 'percentage', value: 10, store: store)
      value = rate.commission_rate_values.build(currency: 'USD', min_amount: 10, max_amount: 5)

      expect(value).not_to be_valid
      expect(value.errors[:max_amount]).to be_present
    end

    it 'scopes the code to the store' do
      Spree::CommissionRate.create!(name: 'Commission rate 8', kind: 'percentage', value: 10, store: store, code: 'standard')
      other_store = spree_stores(:other)

      expect(Spree::CommissionRate.new(
               name: 'Commission rate 9',
               kind: 'percentage',
               value: 10,
               store: store,
               code: 'standard'
             )).not_to be_valid
      expect(Spree::CommissionRate.new(
               name: 'Commission rate 10',
               kind: 'percentage',
               value: 10,
               store: other_store,
               code: 'standard'
             )).to be_valid
    end

    # Rates are paranoid, so the unique index has to ignore deleted rows or a
    # store could never reuse the code of a rate it had retired.
    it 'lets a store reuse the code of a rate it retired' do
      Spree::CommissionRate.create!(
        name: 'Commission rate 11',
        kind: 'percentage',
        value: 10,
        store: store,
        code: 'standard'
      ).destroy

      expect {
        Spree::CommissionRate.create!(
          name: 'Commission rate 12',
          kind: 'percentage',
          value: 10,
          store: store,
          code: 'standard'
        )
      }.not_to raise_error
    end

    # The validation is case-insensitive, so the stored value has to be too —
    # otherwise the index would let "Foo" past "foo" on a concurrent write.
    it 'stores a code in one case, so the database enforces what the validation promises' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 13',
        kind: 'percentage',
        value: 10,
        store: store,
        code: '  Standard  '
      )

      expect(rate.code).to eq('standard')
      expect(Spree::CommissionRate.new(
               name: 'Commission rate 14',
               kind: 'percentage',
               value: 10,
               store: store,
               code: 'STANDARD'
             )).not_to be_valid
    end

    it 'allows several rates to carry no code at all' do
      Spree::CommissionRate.create!(name: 'Commission rate 15', kind: 'percentage', value: 10, store: store, code: nil)

      expect {
        Spree::CommissionRate.create!(
          name: 'Commission rate 16',
          kind: 'percentage',
          value: 10,
          store: store,
          code: nil
        )
      }.not_to raise_error
    end
  end

  describe '#applies_to_currency?' do
    it 'accepts any currency for a percentage' do
      rate = Spree::CommissionRate.new(name: 'Commission rate 17', value: 10, kind: 'percentage')

      expect(rate.applies_to_currency?('EUR')).to be true
      expect(rate.applies_to_currency?('USD')).to be true
    end

    # A flat fee charges what it states, where it states it. Converting one
    # currency's figure into another would invent a fee nobody set, so a sale
    # in an unstated currency falls through to the next rate.
    it 'holds a flat fee to the currencies it states an amount in' do
      rate = create_flat_fee(amounts: { 'USD' => 5, 'GBP' => 4 })

      expect(rate.applies_to_currency?('usd')).to be true
      expect(rate.applies_to_currency?('GBP')).to be true
      expect(rate.applies_to_currency?('EUR')).to be false
    end

    # Capping the dollar fee is not a statement that euro sales earn nothing.
    # The percentage still charges; only the bound stays behind.
    it 'still charges a percentage in a currency it set no bounds for' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 18',
        kind: 'percentage',
        value: 10,
        store: store,
        bounds: { 'USD' => { max_amount: 20 } }
      )

      expect(rate.applies_to_currency?('EUR')).to be true
    end
  end

  describe 'floors and caps' do
    it 'reads each bound in its own currency' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 19',
        kind: 'percentage',
        value: 10,
        store: store,
        bounds: { 'USD' => { min_amount: 2, max_amount: 20 },
                  'PLN' => { max_amount: 80 } }
      )

      expect(rate.min_amount_for('usd')).to eq(2)
      expect(rate.max_amount_for('USD')).to eq(20)
      expect(rate.min_amount_for('PLN')).to be_nil
      expect(rate.max_amount_for('EUR')).to be_nil
    end

    it 'reports only the currencies it bounds' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 20',
        kind: 'percentage',
        value: 10,
        store: store,
        bounds: { 'USD' => { max_amount: 20 } }
      )

      expect(rate.bounds.keys).to eq(['USD'])
    end

    # Bounds and flat fee amounts share a row, and are written by two different
    # fields. Neither write may quietly erase the other.
    it 'keeps a flat fee when its bounds are cleared' do
      rate = create_flat_fee(amounts: { 'USD' => 5 }, bounds: { 'USD' => { max_amount: 20 } })

      rate.update!(bounds: {})

      expect(rate.amount_for('USD')).to eq(5)
      expect(rate.max_amount_for('USD')).to be_nil
    end

    it 'keeps a bound when a currency is dropped from the flat fee' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 21',
        kind: 'percentage',
        value: 10,
        store: store,
        bounds: { 'USD' => { max_amount: 20 } }
      )

      rate.update!(amounts: {})

      expect(rate.max_amount_for('USD')).to eq(20)
    end

    it 'retires a currency dropped from the bounds' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 22',
        kind: 'percentage',
        value: 10,
        store: store,
        bounds: { 'USD' => { max_amount: 20 }, 'PLN' => { max_amount: 80 } }
      )

      rate.update!(bounds: { 'USD' => { max_amount: 20 } })

      expect(rate.reload.bounds.keys).to eq(['USD'])
    end

    it 'ignores a flat-fee cap for a currency with no stated amount' do
      rate = create_flat_fee(amounts: { 'USD' => 5 })

      rate.update!(bounds: { 'EUR' => { max_amount: 20 } })

      expect(rate.bounds.keys).to eq([])
      expect(rate.applies_to_currency?('EUR')).to be false
    end

    it 'retires a flat fee and its cap when the amount is cleared' do
      rate = create_flat_fee(amounts: { 'USD' => 5, 'GBP' => 4 }, bounds: { 'USD' => { max_amount: 20 } })

      rate.update!(amounts: { 'GBP' => 4 })

      expect(rate.amount_for('USD')).to be_nil
      expect(rate.max_amount_for('USD')).to be_nil
      expect(rate.amount_for('GBP')).to eq(4)
    end

    it 'applies a flat-fee cap when bounds are assigned before amounts' do
      rate = create_flat_fee(amounts: { 'USD' => 5 })

      rate.bounds = { 'EUR' => { max_amount: 20 } }
      rate.amounts = { 'EUR' => 10, 'USD' => 5 }
      rate.save!

      expect(rate.amount_for('EUR')).to eq(10)
      expect(rate.max_amount_for('EUR')).to eq(20)
    end
  end

  describe 'flat fee amounts' do
    it 'charges what it states for the sale currency' do
      rate = create_flat_fee(amounts: { 'USD' => 5, 'GBP' => 4 })

      expect(rate.amount_for('USD')).to eq(5)
      expect(rate.amount_for('gbp')).to eq(4)
      expect(rate.amount_for('EUR')).to be_nil
    end

    # Charging the flat amount again per parcel would bill one sale twice, so
    # a marketplace wanting a flat delivery charge states it as its own rate.
    it 'refuses to also charge delivery' do
      rate = Spree::CommissionRate.new(name: 'Flat fee', kind: 'fixed', value: 0, store: store, amounts: { 'USD' => 5 }, include_shipping: true)

      expect(rate).not_to be_valid
      expect(rate.errors[:include_shipping].first).to match(/already charges for the sale/)
    end

    it 'retires a currency dropped from the set' do
      rate = create_flat_fee(amounts: { 'USD' => 5, 'GBP' => 4 })

      rate.update!(amounts: { 'USD' => 6 })

      expect(rate.reload.amounts).to eq('USD' => 6)
    end
  end

  describe '#matches?' do
    let(:seller) { spree_sellers(:newcomer) }
    let(:other_seller) { spree_sellers(:other_newcomer) }
    let(:cameras) { Spree::Category.create!(name: 'Category 1', store: store) }
    let(:audio) { Spree::Category.create!(name: 'Category 2', store: store) }
    let(:product) { spree_products(:shirt) }
    let(:order) { spree_orders(:empty) }
    let(:line_item) { Spree::LineItem.create!(quantity: 1, order: order, variant: product.default_variant, price: 100) }

    def context(categories: [cameras])
      Spree::Commissions::Context.new(
        seller: seller, order: order, line_item: line_item, categories: categories
      )
    end

    it 'charges every sale when it names nothing' do
      expect(Spree::CommissionRate.create!(
        name: 'Commission rate 23',
        kind: 'percentage',
        value: 10,
        store: store
      ).matches?(context)).to be true
    end

    it 'matches a rule naming the seller' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 24', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])

      expect(rate.reload.matches?(context)).to be true
    end

    it 'does not match a rule naming someone else' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 25', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [other_seller.id])

      expect(rate.reload.matches?(context)).to be false
    end

    # A rule holding several ids means any of them — the OR lives inside the
    # rule, which is why there is no match-policy setting.
    it 'matches when any id in one rule matches' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 26', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::CategoryRule.create!(commission_rate: rate, preferred_category_ids: [cameras.id, audio.id])

      expect(rate.reload.matches?(context)).to be true
    end

    # ...and every rule has to agree, which is what expresses "this seller, in
    # this category" — the pairing a marketplace actually sells.
    it 'requires every rule to agree' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 27', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])
      Spree::CommissionRules::CategoryRule.create!(commission_rate: rate, preferred_category_ids: [audio.id])

      expect(rate.reload.matches?(context)).to be false
    end

    it 'matches a seller-and-category pairing when both hold' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 28', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])
      Spree::CommissionRules::CategoryRule.create!(commission_rate: rate, preferred_category_ids: [cameras.id])

      expect(rate.reload.matches?(context)).to be true
    end

    # A rule left empty by a half-finished form narrows nothing. It must not
    # be read as "every seller" — that would charge sales nobody targeted.
    it 'does not match a rule that names nobody' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 29', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate)

      expect(rate.reload.matches?(context)).to be false
    end

    # The rule kind that could not exist while a rule could only name a record.
    describe 'a value band' do
      it 'matches inside the band' do
        rate = Spree::CommissionRate.create!(name: 'Commission rate 30', kind: 'percentage', value: 10, store: store)
        Spree::CommissionRules::ItemTotalRule.create!(commission_rate: rate, preferred_min_amount: 50, preferred_max_amount: 200)

        expect(rate.reload.matches?(context)).to be true
      end

      it 'does not match below it' do
        rate = Spree::CommissionRate.create!(name: 'Commission rate 31', kind: 'percentage', value: 10, store: store)
        Spree::CommissionRules::ItemTotalRule.create!(commission_rate: rate, preferred_min_amount: 500)

        expect(rate.reload.matches?(context)).to be false
      end

      # The band has to weigh the sale exactly as the fee will. On a
      # tax-inclusive store a 100 item carrying 20 of VAT is worth 80 to the
      # seller, so a band drawn under 100 must admit it — otherwise the fee
      # charges on a figure the band never saw.
      it 'weighs the sale the same way the fee will' do
        line_item.update_columns(included_tax_total: 20)
        rate = Spree::CommissionRate.create!(name: 'Commission rate 32', kind: 'percentage', value: 10, store: store)
        Spree::CommissionRules::ItemTotalRule.create!(commission_rate: rate, preferred_max_amount: 90)

        expect(rate.reload.matches?(context)).to be true
      end

      # Bounds meet at a number without covering it twice, so two bands can be
      # laid end to end.
      it 'treats the ceiling as exclusive' do
        rate = Spree::CommissionRate.create!(name: 'Commission rate 33', kind: 'percentage', value: 10, store: store)
        Spree::CommissionRules::ItemTotalRule.create!(commission_rate: rate, preferred_max_amount: 100)

        expect(rate.reload.matches?(context)).to be false
      end
    end
  end

  describe '#rules=' do
    let(:seller) { spree_sellers(:newcomer) }
    let(:category) { Spree::Category.create!(name: 'Category 3', store: store) }

    it 'replaces the rate targeting wholesale' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 34', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])

      rate.update!(rules: [{ type: 'category_rule', preferences: { category_ids: [category.prefixed_id] } }])

      expect(rate.reload.commission_rules.map(&:class)).to eq([Spree::CommissionRules::CategoryRule])
      expect(rate.commission_rules.first.preferred_category_ids.map(&:to_s)).to eq([category.id.to_s])
    end

    # One rule per kind, so naming a kind means "this condition should now say
    # that" — the edit lands on the rule already there rather than building a
    # second one beside it.
    it 'edits the rule of a kind the rate already carries' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 35', kind: 'percentage', value: 10, store: store)
      first_seller = spree_sellers(:other_newcomer)
      second_seller = Spree::Seller.create!(name: 'Seller 1', store: store)
      rate.update!(rules: [{ type: 'seller_rule', preferences: { seller_ids: [first_seller.prefixed_id] } }])

      rate.update!(rules: [{ type: 'seller_rule', preferences: { seller_ids: [second_seller.prefixed_id] } }])

      expect(rate.reload.commission_rules.count).to eq(1)
      expect(rate.commission_rules.first.preferred_seller_ids.map(&:to_s)).to eq([second_seller.id.to_s])
    end

    it 'clears the targeting when given nothing' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 36', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])

      rate.update!(rules: [])

      expect(rate.reload.commission_rules).to be_empty
    end

    # A rule can only be pointed at records of the rate's own store — the
    # preference writer checks as it writes, so the caller is told rather than
    # having the id silently dropped.
    it 'refuses a record belonging to another marketplace' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 37', kind: 'percentage', value: 10, store: store)
      foreign_seller = Spree::Seller.create!(name: 'Seller 2', store: spree_stores(:other))

      expect {
        rate.update!(rules: [{ type: 'seller_rule', preferences: { seller_ids: [foreign_seller.prefixed_id] } }])
      }.to raise_error(Spree::Preferences::InvalidPreferences, %r{/rules/0/preferences/seller_ids})
    end

    it 'builds rules on a rate that does not exist yet' do
      rate = Spree::CommissionRate.create!(
        name: 'Commission rate 38',
        kind: 'percentage',
        value: 10,
        store: store,
        rules: [{ type: 'seller_rule', preferences: { seller_ids: [seller.prefixed_id] } }]
      )

      expect(rate.reload.commission_rules.map(&:class)).to eq([Spree::CommissionRules::SellerRule])
    end
  end

  describe 'ordering' do
    # The list IS the precedence, so a new rate has to take effect on
    # creation — appending would file it behind the catch-all that already
    # matches everything, leaving it dead on arrival.
    it 'walks the list top-down' do
      bottom = Spree::CommissionRate.create!(name: 'Commission rate 39', kind: 'percentage', value: 10, store: store)
      top = Spree::CommissionRate.create!(name: 'Commission rate 40', kind: 'percentage', value: 10, store: store)

      expect(described_class.ordered.to_a).to eq([top, bottom])
      # Reloaded: inserting at the top pushes the other row down in the
      # database, which an already-loaded record knows nothing about.
      expect(top.reload.position).to be < bottom.reload.position
    end

    it 'keeps one marketplace positions out of another' do
      other_store = spree_stores(:other)
      mine = Spree::CommissionRate.create!(name: 'Commission rate 41', kind: 'percentage', value: 10, store: store)
      theirs = Spree::CommissionRate.create!(name: 'Commission rate 42', kind: 'percentage', value: 10, store: other_store)

      expect(mine.position).to eq(theirs.position)
      expect(described_class.for_store(store).ordered.to_a).to eq([mine])
    end

    it 'reorders on demand' do
      top = Spree::CommissionRate.create!(name: 'Commission rate 43', kind: 'percentage', value: 10, store: store)
      bottom = Spree::CommissionRate.create!(name: 'Commission rate 44', kind: 'percentage', value: 10, store: store)

      bottom.move_to_top

      expect(described_class.ordered.to_a).to eq([bottom, top])
    end
  end

  # A rate is paranoid, so `destroy` is a soft delete — and cascading from one
  # would take rules that cannot be restored with it.
  describe 'retiring a rate' do
    let(:seller) { spree_sellers(:newcomer) }

    # Retired, not deleted: a commission line is explained by the rule that
    # matched it, so the conditions have to stay readable after the rate stops
    # applying to anything.
    it 'retires its rules with it rather than deleting them' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 45', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [seller.id])

      rate.destroy

      expect(Spree::CommissionRule.where(commission_rate_id: rate.id)).to be_empty
      retired = Spree::CommissionRule.with_deleted.find_by(commission_rate_id: rate.id)
      expect(retired.preferred_seller_ids.map(&:to_s)).to eq([seller.id.to_s])
    end

    # "Which rate charged this" has to stay answerable after the rate is
    # retired; the rate itself is still there to read through with_deleted.
    it 'leaves the lines it already charged pointing at it' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 46', kind: 'percentage', value: 10, store: store)
      order = spree_orders(:empty)
      line = Spree::CommissionLine.create!(
        order: order,
        seller: seller,
        line_item: Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt)),
        commission_rate: rate,
        kind: 'percentage',
        rate: 10,
        amount: 10,
        total: 10,
        currency: 'USD'
      )

      rate.destroy

      expect(line.reload.commission_rate_id).to eq(rate.id)
    end
  end

  describe '#global?' do
    it 'is true for a rate that names nothing' do
      expect(Spree::CommissionRate.create!(name: 'Commission rate 47', kind: 'percentage', value: 10, store: store)).to be_global
    end

    it 'is false once it carries a rule' do
      rate = Spree::CommissionRate.create!(name: 'Commission rate 48', kind: 'percentage', value: 10, store: store)
      Spree::CommissionRules::SellerRule.create!(commission_rate: rate, preferred_seller_ids: [spree_sellers(:newcomer).id])

      expect(rate.reload).not_to be_global
    end
  end
end
