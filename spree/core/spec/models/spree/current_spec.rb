require 'spec_helper'

RSpec.describe Spree::Current do
  use_record_fixtures

  after do
    described_class.reset
  end

  describe '#store' do
    context 'when store is not set' do
      it 'returns the default store' do
        expect(described_class.store).to eq(Spree::Store.default)
      end
    end
  end

  describe '#currency' do
    context 'when currency is not set' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          supported_currencies: 'USD,EUR,GBP',
          default: true,
          default_currency: 'GBP'
        )
      end

      it 'returns the default currency from the store' do
        expect(described_class.currency).to eq('GBP')
      end
    end
  end

  describe '#tax_country' do
    context 'when tax_country is not set' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 2',
          code: 'other-2',
          url: 'other2.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true
        )
      end
      let(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
      end

      it 'falls back to the market being browsed' do
        described_class.market = market

        expect(described_class.tax_country).to eq(market.default_country)
      end

      it 'falls back to the store country when the market has none' do
        allow(market).to receive(:default_country).and_return(nil)
        described_class.market = market

        expect(described_class.tax_country).to eq(store.default_country)
      end
    end
  end

  describe '#locale' do
    context 'when locale is not set but market has a default locale' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 3',
          code: 'other-3',
          url: 'other3.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true,
          default_locale: 'en'
        )
      end
      let!(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 2',
          currency: 'USD',
          store: store,
          default: true,
          default_locale: 'de'
        )
      end

      it 'returns the market default locale' do
        expect(described_class.locale).to eq('de')
      end
    end

    context 'when locale is not set and no market exists' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 4',
          code: 'other-4',
          url: 'other4.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true,
          default_locale: 'en'
        )
      end

      it 'returns the store default locale' do
        expect(described_class.locale).to eq('en')
      end
    end

    context 'when the store has no default locale' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 5',
          code: 'other-5',
          url: 'other5.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true,
          default_locale: nil
        )
      end

      it 'falls back to the I18n default locale' do
        expect(described_class.locale).to eq(I18n.default_locale.to_s)
      end
    end
  end

  describe '#content_locale' do
    context 'when content_locale is not set' do
      it 'falls back to the application default locale' do
        expect(described_class.content_locale).to eq(I18n.default_locale.to_s)
      end

      it 'does not fall back to the store default locale' do
        # Outside a request nothing assigns the content locale; deriving it
        # from the store would silently change how jobs and rake tasks read
        # translated attributes.
        Spree::Store.create!(
          name: 'Other Store 6',
          code: 'other-6',
          url: 'other6.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true,
          default_locale: 'de'
        )
        expect(described_class.content_locale).to eq(I18n.default_locale.to_s)
      end
    end
  end

  describe '#market' do
    context 'when market is not set' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 7',
          code: 'other-7',
          url: 'other7.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true
        )
      end
      let!(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('IT')],
          name: 'Market 3',
          currency: 'USD',
          default_locale: 'en',
          store: store,
          default: true
        )
      end

      it 'returns the default market from the store' do
        expect(described_class.market).to eq(market)
      end
    end
  end

  describe '#global_pricing_context' do
    let!(:store) do
      Spree::Store.create!(
        name: 'Other Store 8',
        code: 'other-8',
        url: 'other8.example.com',
        mail_from_address: 'no-reply@example.com',
        supported_currencies: 'USD,EUR,GBP',
        default: true,
        default_currency: 'USD'
      )
    end
    let(:market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('ES')],
        name: 'Market 4',
        currency: 'USD',
        default_locale: 'en',
        store: store
      )
    end

    before do
      described_class.store = store
      described_class.currency = 'USD'
      described_class.market = market
    end

    it 'uses the current store' do
      expect(described_class.global_pricing_context.store).to eq(store)
    end

    it 'uses the current currency' do
      expect(described_class.global_pricing_context.currency).to eq('USD')
    end

    it 'uses the country whose tax applies' do
      described_class.tax_country = Spree::Country.by_iso('PT')

      expect(described_class.global_pricing_context.country.iso).to eq('PT')
    end

    it 'falls back to the market country when none was set' do
      expect(described_class.global_pricing_context.country).to eq(market.default_country)
      expect(described_class.global_pricing_context.country).to be_present
    end

    it 'uses the current market' do
      expect(described_class.global_pricing_context.market).to eq(market)
    end

    it 'memoizes the context' do
      context1 = described_class.global_pricing_context
      context2 = described_class.global_pricing_context
      expect(context1).to be(context2)
    end
  end

  describe '#price_lists' do
    let!(:store) do
      Spree::Store.create!(
        name: 'Other Store 9',
        code: 'other-9',
        url: 'other9.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        default: true
      )
    end
    let!(:other_store) { spree_stores(:other) }
    let!(:active_price_list) { Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: store, position: 1) }
    let!(:scheduled_price_list) do
      Spree::PriceList.create!(
        name: 'Price List 2',
        status: 'scheduled',
        store: store,
        position: 2,
        starts_at: 1.day.ago,
        ends_at: 1.day.from_now
      )
    end
    let!(:inactive_price_list) { Spree::PriceList.create!(name: 'Price List 3', status: 'inactive', store: store) }
    let!(:other_store_price_list) { Spree::PriceList.create!(name: 'Price List 4', status: 'active', store: other_store) }

    before do
      described_class.store = store
    end

    it 'returns price lists for the current store' do
      expect(described_class.price_lists).to include(active_price_list)
      expect(described_class.price_lists).not_to include(other_store_price_list)
    end

    it 'includes scheduled price lists within date range' do
      expect(described_class.price_lists).to include(scheduled_price_list)
    end

    it 'excludes inactive price lists' do
      expect(described_class.price_lists).not_to include(inactive_price_list)
    end

    it 'excludes catalog-owned price lists — pricing reaches them through the catalog walk' do
      owned = Spree::PriceList.create!(
        name: 'Price List 5',
        status: 'active',
        store: store,
        catalog: Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store)
      )

      expect(described_class.price_lists).not_to include(owned)
    end

    it 'returns price lists ordered by position' do
      expect(described_class.price_lists.to_a).to eq([active_price_list, scheduled_price_list])
    end

    it 'memoizes the price lists' do
      lists1 = described_class.price_lists
      lists2 = described_class.price_lists
      expect(lists1).to be(lists2)
    end
  end

  describe '#catalogs_for' do
    let(:store) { @default_store }
    let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let!(:assigned_catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store) }
    let!(:other_catalog) { Spree::Catalog.create!(name: 'Wholesale Catalog 3', active: true, store: store) }

    before do
      Spree::CatalogAssignment.create!(catalog: assigned_catalog, assignable: company)
      described_class.store = store
    end

    it 'returns only catalogs that apply to the buyer, not every catalog in the store' do
      expect(described_class.catalogs_for(company: company)).to eq([assigned_catalog])
      expect(described_class.catalogs_for(company: company)).not_to include(other_catalog)
    end

    it 'memoizes the applicable set for the same buyer' do
      first = described_class.catalogs_for(company: company)
      second = described_class.catalogs_for(company: company)
      expect(first).to be(second)
    end

    it 'does not reuse one buyer set for another' do
      other_company = Spree::Company.create!(name: 'Acme Corp 2', store: store)
      other_assigned = Spree::Catalog.create!(name: 'Wholesale Catalog 4', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: other_assigned, assignable: other_company)

      expect(described_class.catalogs_for(company: company)).to eq([assigned_catalog])
      expect(described_class.catalogs_for(company: other_company)).to eq([other_assigned])
    end

    it 'drops the memoized set when a catalog is written' do
      expect(described_class.catalogs_for(company: company)).to eq([assigned_catalog])

      created = Spree::Catalog.create!(name: 'Wholesale Catalog 5', active: true, store: store)
      Spree::CatalogAssignment.create!(catalog: created, assignable: company)

      expect(described_class.catalogs_for(company: company)).to contain_exactly(assigned_catalog, created)
    end
  end

  describe '.with_store' do
    it 'keeps who is acting, which does not change with the store' do
      admin = spree_admin_users(:admin)
      described_class.actor = admin

      expect(described_class.with_store(spree_stores(:other)) { described_class.actor }).to eq(admin)
    end

    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 10',
        code: 'other-10',
        url: 'other10.example.com',
        mail_from_address: 'no-reply@example.com',
        supported_currencies: 'USD,EUR,GBP',
        default_currency: 'GBP'
      )
    end
    let(:other_store) do
      Spree::Store.create!(
        name: 'Other Store 11',
        code: 'other-11',
        url: 'other11.example.com',
        mail_from_address: 'no-reply@example.com',
        supported_currencies: 'USD,EUR,GBP',
        default_currency: 'PLN'
      )
    end

    it 'runs the block in the store and restores the previous context afterwards' do
      described_class.store = store
      described_class.currency = 'EUR'

      inside = described_class.with_store(other_store) { [described_class.store, described_class.currency] }

      expect(inside).to eq([other_store, 'PLN'])
      expect([described_class.store, described_class.currency]).to eq([store, 'EUR'])
    end

    # A sweep walks stores one after another in the same job, so what one
    # store resolved must not answer for the next.
    it "does not carry one store's resolved context into the next" do
      described_class.with_store(store) { described_class.channel }

      expect(described_class.with_store(other_store) { described_class.channel }).to eq(other_store.default_channel)
    end
  end

  describe '.with_content_locale' do
    it 'runs the block in the given locale' do
      expect(described_class.with_content_locale('nl') { described_class.content_locale }).to eq('nl')
    end

    it 'restores an assigned content locale afterwards' do
      described_class.content_locale = 'de'

      described_class.with_content_locale('nl') { :noop }

      expect(described_class.content_locale).to eq('de')
    end

    it 'accepts a symbol, which the column fallback compares as a string' do
      expect(described_class.with_content_locale(:nl) { described_class.content_locale }).to eq('nl')
    end

    # Left assigned, one store's locale would answer for whatever this job or
    # thread reads next.
    it 'leaves the content locale unassigned where it was unassigned before' do
      described_class.with_content_locale('nl') { :noop }

      expect(described_class.attributes[:content_locale]).to be_nil
    end
  end

  describe '.reset' do
    let(:store) { spree_stores(:other) }
    let(:country) { Spree::Country.by_iso('NL') }

    before do
      described_class.store = store
      described_class.currency = 'EUR'
      described_class.tax_country = country
    end

    it 'resets all attributes' do
      described_class.reset

      # After reset, store returns default, not the set store
      expect(described_class.store).not_to eq(store)
      expect(described_class.store).to eq(Spree::Store.default)

      # Currency falls back to store default
      expect(described_class.currency).not_to eq('EUR')

      # Tax country falls back to the store's own
      expect(described_class.tax_country).not_to eq(country)
    end

    it 'clears memoized price_lists' do
      # Access price_lists to memoize
      described_class.price_lists

      described_class.reset

      # After reset, price_lists should be fetched fresh
      expect(described_class.instance_variable_get(:@price_lists)).to be_nil
    end

    it 'clears memoized applicable catalogs' do
      described_class.catalogs_for

      described_class.reset

      expect(described_class.instance_variable_get(:@applicable_catalogs)).to be_nil
    end

    it 'clears memoized global_pricing_context' do
      # Access global_pricing_context to memoize
      described_class.global_pricing_context

      described_class.reset

      # After reset, global_pricing_context should be fetched fresh
      expect(described_class.instance_variable_get(:@global_pricing_context)).to be_nil
    end
  end

  describe '#provider_cache' do
    # Carrier quotes are request-scoped; leaking them across requests would
    # price one customer's checkout with another's destination.
    it 'is cleared between requests' do
      described_class.provider_cache[:quote] = 'cached'

      described_class.reset

      expect(described_class.provider_cache).to eq({})
    end
  end

  describe '#integrations' do
    it 'loads the current store\'s active integrations once and serves the snapshot' do
      active = Spree::Integration.create!(type: 'Spree::Integration', store: @default_store, active: true)

      expect(described_class.integrations).to eq([active])
      expect(described_class.integrations.object_id).to eq(described_class.integrations.object_id)
    end

    # The activate-and-verify flow writes an integration mid-request; later
    # reads must see it rather than the snapshot taken before.
    it 'drops the snapshot when an integration is written' do
      expect(described_class.integrations).to eq([])

      connected = Spree::Integration.create!(type: 'Spree::Integration', store: @default_store, active: true)

      expect(described_class.integrations).to eq([connected])
    end
  end
end
