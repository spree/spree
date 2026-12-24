require 'spec_helper'

describe Spree::TaxRate, type: :model do
  use_record_fixtures

  describe 'jurisdiction matching' do
    let(:germany) { Spree::Country.by_iso('DE') }
    let(:berlin) { Spree::State.new(abbr: 'BE', name: 'Berlin', country_code: germany.iso) }
    let(:france) { Spree::Country.by_iso('FR') }
    let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
    # A name that resolves to no subdivision: 'Berlin' would be promoted to
    # its ISO code (BE) now that Germany carries the gem's subdivision list,
    # and these examples are about an address whose jurisdiction is unknown.
    let(:german_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: germany.iso,
        state_code: nil,
        state_name: 'Somewhere'
      )
    end

    it 'falls back to rates that tax everywhere when the jurisdiction is unknown' do
      worldwide = Spree::TaxRate.create!(name: 'Tax Rate 1', amount: 0.1, country_code: nil, tax_category: tax_category)
      Spree::TaxRate.create!(name: 'Tax Rate 2', amount: 0.1, country_code: germany&.iso, tax_category: tax_category)

      # A rate naming no country taxes everywhere, so it still applies when we
      # cannot say where the sale is — a country-specific one does not.
      expect(described_class.for_jurisdiction(nil)).to eq([worldwide])
    end

    it 'reads a jurisdiction off an address, or takes the pair directly' do
      rate = Spree::TaxRate.create!(name: 'Tax Rate 3', amount: 0.1, country_code: germany&.iso, tax_category: tax_category)
      Spree::TaxRate.create!(name: 'Tax Rate 4', amount: 0.1, country_code: france&.iso, tax_category: tax_category)

      expect(described_class.for_address(german_address)).to eq([rate])
      expect(described_class.for_jurisdiction(germany.iso)).to eq([rate])
    end

    it 'matches every rate configured for that country' do
      standard = Spree::TaxRate.create!(name: 'Tax Rate 5', country_code: germany&.iso, amount: 0.19, tax_category: tax_category)
      reduced = Spree::TaxRate.create!(
        name: 'Tax Rate 2',
        country_code: germany&.iso,
        amount: 0.07,
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 2')
      )

      expect(described_class.for_address(german_address)).to match_array([standard, reduced])
    end

    it 'matches a rate that taxes every country' do
      worldwide = Spree::TaxRate.create!(name: 'Tax Rate 7', amount: 0.1, country_code: nil, tax_category: tax_category)

      expect(described_class.for_address(german_address)).to eq([worldwide])
    end

    context 'with state-level rates' do
      let(:berlin_address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '2 Lovely Street',
          city: 'New York',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          country_code: germany.iso,
          state_code: berlin.abbr
        )
      end

      it 'matches the state rate alongside the country rate' do
        country_rate = Spree::TaxRate.create!(
          name: 'Tax Rate 8',
          amount: 0.1,
          country_code: germany&.iso,
          tax_category: tax_category
        )
        state_rate = Spree::TaxRate.create!(
          name: 'Tax Rate 3',
          amount: 0.1,
          country_code: germany&.iso,
          state_code: berlin&.abbr,
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 3')
        )

        expect(described_class.for_address(berlin_address)).to match_array([country_rate, state_rate])
      end

      it 'does not match another state rate' do
        hamburg = Spree::State.new(abbr: 'HH', name: 'Hamburg', country_code: germany.iso)
        Spree::TaxRate.create!(
          name: 'Tax Rate 10',
          amount: 0.1,
          country_code: germany&.iso,
          state_code: hamburg&.abbr,
          tax_category: tax_category
        )

        expect(described_class.for_address(berlin_address)).to be_empty
      end

      it 'does not match a state rate for an address with no state' do
        Spree::TaxRate.create!(
          name: 'Tax Rate 11',
          amount: 0.1,
          country_code: germany&.iso,
          state_code: berlin&.abbr,
          tax_category: tax_category
        )

        expect(described_class.for_address(german_address)).to be_empty
      end
    end

    # Writes reject a state code from another country; a stored one — left by
    # registry drift — simply never matches an address, which is what the
    # mismatch always meant.
    it 'never matches when the state code belongs to another country' do
      rate = Spree::TaxRate.create!(name: 'Tax Rate 12', amount: 0.1, country_code: 'FR', tax_category: tax_category)
      rate.update_columns(state_code: berlin&.abbr)

      expect(described_class.for_address(german_address)).to be_empty
    end

    it 'matches regardless of the case a code was entered in' do
      rate = Spree::TaxRate.create!(name: 'Tax Rate 13', amount: 0.1, country_code: 'de', tax_category: tax_category)

      expect(rate.country_code).to eq('DE')
      expect(described_class.for_address(german_address)).to eq([rate])
    end
  end

  describe 'estimating through the tax provider' do
    # The EU one-stop-shop case: a catalogue priced gross for a market of
    # several countries. Every customer pays the price as entered, with their
    # own country's tax inside it.
    context 'for MOSS taxation in Europe' do
      let(:germany) { Spree::Country.by_iso('DE') }
      let(:france) { Spree::Country.by_iso('FR') }
      let(:india) { Spree::Country.by_iso('IN') }

      let(:moss_category) { Spree::TaxCategory.create!(name: 'Digital Goods') }
      let(:normal_category) { Spree::TaxCategory.create!(name: 'Analogue Goods') }

      let!(:german_vat) do
        Spree::TaxRate.create!(name: 'German VAT', amount: 0.19, tax_category: moss_category, country_code: germany&.iso)
      end
      let!(:french_vat) do
        Spree::TaxRate.create!(name: 'French VAT', amount: 0.25, tax_category: moss_category, country_code: france&.iso)
      end
      # Physical goods are taxed where they ship from, so both EU countries
      # carry the same rate — one row each, a zone spanning both being gone.
      let!(:german_goods_vat) do
        Spree::TaxRate.create!(name: 'EU VAT (DE)', amount: 0.19, tax_category: normal_category, country_code: germany&.iso)
      end
      let!(:french_goods_vat) do
        Spree::TaxRate.create!(name: 'EU VAT (FR)', amount: 0.19, tax_category: normal_category, country_code: france&.iso)
      end

      let(:download) do
        spree_products(:shirt).tap do |product|
          product.update!(tax_category: moss_category, prices: [{ currency: 'USD', amount: 100 }])
        end.reload
      end
      let(:tshirt) do
        spree_products(:cap).tap do |product|
          product.update!(tax_category: normal_category, prices: [{ currency: 'USD', amount: 100 }])
        end.reload
      end
      let(:order) { spree_orders(:empty).tap { |order| order.update!(ship_address: nil, bill_address: nil) } }

      # Before an address the market's first country is the tax country, which
      # is Germany here.
      before { @default_store.default_market.update!(countries: [germany], tax_inclusive: true) }

      ZIPCODES = { 'DE' => '10115', 'FR' => '75001', 'IN' => '110001' }.freeze

      # India requires a subdivision, so it gets a real one; the EU countries
      # don't, and keep free text there.
      def ship_to(country)
        state = country.states_required? ? country.states.first : nil
        order.update!(
          ship_address: Spree::Address.create!(
            first_name: 'John',
            last_name: 'Doe',
            address1: '3 Lovely Street',
            city: 'New York',
            company: 'Company',
            phone: '555-555-0199',
            country_code: country.iso,
            state_code: state&.abbr,
            state_name: state ? nil : 'Somewhere',
            zipcode: ZIPCODES.fetch(country.iso)
          )
        )
        order.update_line_item_prices!
      end

      context 'a download' do
        before { Spree::Orders::AddItem.call(order: order, variant: download.default_variant) }

        it 'without an address costs 100 euros including tax' do
          order.recalculate_totals!
          expect(order.display_total).to eq(Spree::Money.new(100))
          expect(order.included_tax_total).to eq(15.97)
        end

        it 'to germany costs 100 euros including tax' do
          ship_to(germany)
          order.recalculate_totals!
          expect(order.display_total).to eq(Spree::Money.new(100))
          expect(order.included_tax_total).to eq(15.97)
        end

        it 'to france costs 100 euros with French tax inside it' do
          ship_to(france)
          order.recalculate_totals!
          expect(order.display_total).to eq(Spree::Money.new(100))
          expect(order.included_tax_total).to eq(20)
          expect(order.additional_tax_total).to eq(0)
        end

        it 'to somewhere untaxed costs 100 euros with no tax' do
          ship_to(india)
          order.recalculate_totals!
          expect(order.included_tax_total).to eq(0)
          expect(order.display_total).to eq(Spree::Money.new(100))
        end
      end

      context 'a t-shirt' do
        before { Spree::Orders::AddItem.call(order: order, variant: tshirt.default_variant) }

        it 'to germany costs 100 euros including tax' do
          ship_to(germany)
          order.recalculate_totals!
          expect(order.display_total).to eq(Spree::Money.new(100))
          expect(order.included_tax_total).to eq(15.97)
        end

        it 'to france costs 100 euros including tax' do
          ship_to(france)
          order.recalculate_totals!
          expect(order.display_total).to eq(Spree::Money.new(100.00))
          expect(order.included_tax_total).to eq(15.97)
          expect(order.additional_tax_total).to eq(0)
        end

        it 'to somewhere untaxed costs 100 euros with no tax' do
          ship_to(india)
          order.recalculate_totals!
          expect(order.included_tax_total).to eq(0)
          expect(order.display_total).to eq(Spree::Money.new(100))
        end
      end
    end

    describe 'tax line lifecycle around rate deletion' do
      let(:country) { Spree::Country.by_iso('US') }
      let!(:order) { spree_orders(:empty).tap { |order| order.update!(ship_address: spree_addresses(:home)) } }
      let(:category) { Spree::TaxCategory.create!(name: 'Taxable Foo') }
      let!(:rate) do
        Spree::TaxRate.create!(name: 'Tax Rate #1', amount: 0.1, tax_category: category, country_code: country&.iso)
      end
      let(:taxable) { spree_products(:shirt).tap { |product| product.update!(tax_category: category) } }
      let!(:line_item) { Spree::Orders::AddItem.call(order: order, variant: taxable.default_variant).value }

      before { order.tax_provider.estimate(order) }

      it 'keeps the tax line with snapshots when the rate is deleted' do
        expect(order.tax_lines.reload.count).to eq(1)

        rate.destroy!
        tax_line = order.tax_lines.reload.sole
        expect(tax_line.tax_rate_id).to be_nil
        expect(tax_line.rate).to eq(0.1)
      end

      it 'drops the line on the next estimate after the rate is gone' do
        rate.destroy!
        order.tax_provider.estimate(order)
        expect(order.tax_lines.reload).to be_empty
      end
    end
  end

  describe '#adjustment_label' do
    it 'returns the name and amount for the tax rate' do
      tax_rate = Spree::TaxRate.new(name: 'Sales Tax', amount: 0.1)
      expect(tax_rate.adjustment_label).to eq('Sales Tax 10%')
    end

    it 'leaves the percentage out when the amount is 0' do
      tax_rate = Spree::TaxRate.new(name: 'Sales Tax', amount: 0)
      expect(tax_rate.adjustment_label).to eq('Sales Tax')
    end

    it 'says so when the tax is inside the price' do
      tax_rate = Spree::TaxRate.new(name: 'VAT', amount: 0.2)
      expect(tax_rate.adjustment_label(included: true)).to eq('VAT 20% (Included in Price)')
    end
  end

  describe 'percentage conversion' do
    it 'still answers the deprecated #amount_percentage, with a warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/amount_percentage is deprecated/)
      expect(Spree::TaxRate.new(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 7'),
        name: 'Tax Rate 19',
        country_code: 'US',
        amount: 0.0825
      ).amount_percentage).to eq(BigDecimal('8.25'))
    end

    describe '#rate_percent' do
      it 'converts decimal amount to percentage' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 8'),
          name: 'Tax Rate 20',
          country_code: 'US',
          amount: 0.0825
        )
        expect(tax_rate.rate_percent).to eq(8.25)
      end

      it 'returns nil when amount is nil' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 9'),
          name: 'Tax Rate 21',
          country_code: 'US',
          amount: nil
        )
        expect(tax_rate.rate_percent).to be_nil
      end

      it 'handles zero amount' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 10'),
          name: 'Tax Rate 22',
          country_code: 'US',
          amount: 0.0
        )
        expect(tax_rate.rate_percent).to eq(0.0)
      end

      it 'keeps every decimal the rate has' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 11'),
          name: 'Tax Rate 23',
          country_code: 'US',
          amount: 0.12345
        )
        expect(tax_rate.rate_percent).to eq(BigDecimal('12.345'))
      end
    end

    describe '#rate_percent=' do
      # The column keeps five decimals of the fraction; a sixth would be
      # rounded away and charge a rate nobody entered.
      it 'refuses a percentage more precise than the column keeps' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 12'),
          name: 'Tax Rate 24',
          country_code: 'US',
          amount: 0.1
        )
        tax_rate.rate_percent = '7.1255'

        expect(tax_rate).not_to be_valid
        expect(tax_rate.errors.details[:amount]).to include(error: :too_many_decimals, count: 5)
      end

      it 'converts percentage to decimal amount' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 13'),
          name: 'Tax Rate 25',
          country_code: 'US',
          amount: 0.1
        )
        tax_rate.rate_percent = 8.25
        expect(tax_rate.amount).to eq(0.0825)
      end

      it 'sets amount to nil when percentage is nil' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 14'),
          name: 'Tax Rate 26',
          country_code: 'US',
          amount: 0.1
        )
        tax_rate.rate_percent = nil
        expect(tax_rate.amount).to be_nil
      end

      it 'sets amount to nil when percentage is empty string' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 15'),
          name: 'Tax Rate 27',
          country_code: 'US',
          amount: 0.1
        )
        tax_rate.rate_percent = ''
        expect(tax_rate.amount).to be_nil
      end

      it 'handles zero percentage' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 16'),
          name: 'Tax Rate 28',
          country_code: 'US',
          amount: 0.1
        )
        tax_rate.rate_percent = 0
        expect(tax_rate.amount).to eq(0.0)
      end

      it 'handles string percentage values' do
        tax_rate = Spree::TaxRate.new(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 17'),
          name: 'Tax Rate 29',
          country_code: 'US',
          amount: 0.1
        )
        tax_rate.rate_percent = '5.5'
        expect(tax_rate.amount).to eq(0.055)
      end
    end
  end

  describe 'store binding' do
    it 'falls back to the current store' do
      expect(Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 18'),
        name: 'Tax Rate 30',
        country_code: 'US',
        amount: 0.1
      ).store).to eq(@default_store)
    end

    it 'keeps an explicitly assigned store' do
      other_store = spree_stores(:other)
      tax_rate = Spree::TaxRate.create!(
        name: 'VAT',
        country_code: 'US',
        amount: 0.1,
        store: other_store,
        tax_category: Spree::TaxCategory.create!(name: 'Goods', store: other_store)
      )

      expect(tax_rate.store).to eq(other_store)
    end

    it 'requires a name unique within the store' do
      Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 19'),
        country_code: 'US',
        amount: 0.1,
        name: 'VAT'
      )

      expect(Spree::TaxRate.new(
               tax_category: Spree::TaxCategory.create!(name: 'Tax Category 20'),
               country_code: 'US',
               amount: 0.1,
               name: 'VAT'
             )).not_to be_valid
      expect(Spree::TaxRate.new(
               tax_category: Spree::TaxCategory.create!(name: 'Goods', store: spree_stores(:other)),
               store: spree_stores(:other),
               country_code: 'US',
               amount: 0.1,
               name: 'VAT'
             )).to be_valid
    end

    it 'frees the name of a soft-deleted rate' do
      Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 21'),
        country_code: 'US',
        amount: 0.1,
        name: 'VAT'
      ).destroy

      expect(Spree::TaxRate.new(
               tax_category: Spree::TaxCategory.create!(name: 'Tax Category 22'),
               country_code: 'US',
               amount: 0.1,
               name: 'VAT'
             )).to be_valid
    end

    it 'refuses a tax category from another store' do
      tax_rate = Spree::TaxRate.new(
        name: 'Tax Rate 23',
        country_code: 'US',
        amount: 0.1,
        store: @default_store,
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 23', store: spree_stores(:other))
      )

      expect(tax_rate).not_to be_valid
      expect(tax_rate.errors[:tax_category]).to be_present
    end

    it 'only returns rates of the given store' do
      other_store = spree_stores(:other)
      own_rate = Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 24'),
        name: 'Tax Rate 36',
        country_code: 'US',
        amount: 0.1
      )
      Spree::TaxRate.create!(
        name: 'VAT',
        country_code: 'US',
        amount: 0.1,
        store: other_store,
        tax_category: Spree::TaxCategory.create!(name: 'Goods', store: other_store)
      )

      expect(Spree::TaxRate.for_store(@default_store)).to eq([own_rate])
    end
  end
end
