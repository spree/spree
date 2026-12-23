require 'spec_helper'

RSpec.describe Spree::Market, type: :model do
  let(:store) { create(:store) }

  describe 'associations' do
    it 'destroys market_countries on destroy' do
      create(:market, :default, store: store)
      market = create(:market, store: store)
      expect { market.destroy }.to change(Spree::MarketCountry, :count).by(-1)
    end

    context 'when the market is deleted' do
      before { create(:market, :default, store: store) }
      let(:market) { create(:market, store: store) }

      it 'leaves its placed orders in it' do
        order = create(:completed_order_with_totals, store: store, market: market)

        market.destroy!

        expect(order.reload.market_id).to eq(market.id)
        expect(order.market).to eq(market)
        expect(order).to be_valid
      end

      it 'moves a draft order to a live market' do
        order = create(:order, store: store, market: market)

        market.destroy!
        expect(order.reload.market).to be_nil
        order.save!

        expect(order.market).to be_present.and(have_attributes(deleted_at: nil))
      end

      it 'moves a cart to a live market' do
        cart = create(:cart, store: store, market: market)

        market.destroy!
        cart.reload.save!

        expect(cart.market).to be_present.and(have_attributes(deleted_at: nil))
      end
    end
  end

  describe '.for_country' do
    let(:country) { create(:country) }

    it 'finds market by country' do
      market = create(:market, store: store, countries: [country])
      result = described_class.for_country(country, store: store)
      expect(result).to eq(market)
    end

    it 'returns nil when no market matches' do
      other_country = create(:country)
      create(:market, store: store, countries: [country])
      result = described_class.for_country(other_country, store: store)
      expect(result).to be_nil
    end

    it 'returns nil when country is nil' do
      expect(described_class.for_country(nil, store: store)).to be_nil
    end
  end

  describe '.default_for_store' do
    it 'returns default market' do
      create(:market, store: store)
      default = create(:market, :default, store: store)
      expect(described_class.default_for_store(store)).to eq(default)
    end

    it 'falls back to first by position' do
      store.markets.update_all(default: false)
      market = store.markets.order(:position).first
      expect(described_class.default_for_store(store)).to eq(market)
    end

    it 'always resolves — every store owns an auto-created default market' do
      expect(described_class.default_for_store(store)).to eq(store.default_market)
    end
  end

  describe '#supported_locales_list' do
    it 'ignores blank entries in a comma-separated value' do
      market = build(:market, default_locale: 'en', supported_locales: ' , fr, ')
      expect(market.supported_locales_list).to eq(%w[en fr])
    end

    it 'returns default_locale when supported_locales is blank' do
      market = build(:market, default_locale: 'en', supported_locales: nil)
      expect(market.supported_locales_list).to eq(['en'])
    end

    it 'includes both supported_locales and default_locale' do
      market = build(:market, default_locale: 'en', supported_locales: 'fr,de')
      expect(market.supported_locales_list).to eq(['de', 'en', 'fr'])
    end

    it 'deduplicates locales' do
      market = build(:market, default_locale: 'en', supported_locales: 'en,fr')
      expect(market.supported_locales_list).to eq(['en', 'fr'])
    end
  end

  describe '#supported_locales=' do
    let(:market) { build(:market, store: store, default_locale: 'en') }

    it 'joins an array into a comma-separated string' do
      market.supported_locales = %w[fr de]
      expect(market.read_attribute(:supported_locales)).to eq('fr,de')
    end

    it 'accepts a plain string verbatim' do
      market.supported_locales = 'fr,de'
      expect(market.read_attribute(:supported_locales)).to eq('fr,de')
    end

    it 'strips blanks and deduplicates array entries' do
      market.supported_locales = ['fr', '', 'de', 'fr', nil]
      expect(market.read_attribute(:supported_locales)).to eq('fr,de')
    end

    it 'clears the memoized supported_locales_list on assignment' do
      market.supported_locales = %w[fr]
      expect(market.supported_locales_list).to eq(%w[en fr])

      market.supported_locales = %w[de]
      expect(market.supported_locales_list).to eq(%w[de en])
    end

    it 'persists the comma-string after save' do
      market.supported_locales = %w[fr de]
      market.save!
      expect(market.reload.read_attribute(:supported_locales)).to eq('fr,de')
    end
  end

  describe 'locale validation' do
    let(:market) { build(:market, store: store) }

    it 'accepts listed locales' do
      market.default_locale = 'pt-BR'
      market.supported_locales = %w[en-US zh-TW]

      expect(market).to be_valid
    end

    it 'strips spaces from the default locale and each supported locale' do
      market.default_locale = ' de '
      market.supported_locales = [' fr', 'en ']

      expect([market.default_locale, market.read_attribute(:supported_locales)]).to eq(%w[de fr,en])
    end

    it 'rejects a default locale that is not listed, including one listed in another case' do
      market.default_locale = 'pt-br'

      expect(market).not_to be_valid
      expect(market.errors[:default_locale]).to be_present
    end

    it 'rejects supported locales that are not listed, naming them' do
      market.supported_locales = %w[fr xx yy]

      expect(market).not_to be_valid
      expect(market.errors.full_messages.join).to include('xx, yy')
    end

    it 'still saves a market whose stored locale predates the list when the locale does not change' do
      market.save!
      market.update_columns(default_locale: 'legacy', supported_locales: 'legacy')

      expect(market.reload.update(name: 'Renamed')).to be(true)
    end
  end

  describe '#country_codes' do
    it 'returns the sorted ISO codes for assigned countries' do
      de = create(:country, iso: 'DE', name: 'Germany')
      fr = create(:country, iso: 'FR', name: 'France')
      market = create(:market, store: store, countries: [fr, de])

      expect(market.country_codes).to eq(%w[DE FR])
    end

    it 'returns an empty array when no countries are assigned' do
      market = build(:market, store: store, countries: [])
      expect(market.country_codes).to eq([])
    end

    it 'reflects updates made via country_codes=' do
      create(:country, iso: 'DE', name: 'Germany')
      create(:country, iso: 'FR', name: 'France')
      market = build(:market, store: store, countries: [])
      market.country_codes = %w[FR DE]
      expect(market.country_codes).to eq(%w[DE FR])
    end

    it 'round-trips through save/reload' do
      de = create(:country, iso: 'DE', name: 'Germany')
      fr = create(:country, iso: 'FR', name: 'France')
      market = create(:market, store: store, countries: [de, fr])
      expect(market.reload.country_codes).to eq(%w[DE FR])
    end
  end

  describe '#country_codes=' do
    let!(:de) { create(:country, iso: 'DE', name: 'Germany') }
    let!(:fr) { create(:country, iso: 'FR', name: 'France') }
    let!(:italy) { create(:country, iso: 'IT', name: 'Italy') }

    it 'resolves ISO codes to Country records' do
      market = build(:market, store: store, countries: [])
      market.country_codes = %w[DE FR]
      expect(market.countries).to contain_exactly(de, fr)
    end

    it 'is case-insensitive' do
      market = build(:market, store: store, countries: [])
      market.country_codes = %w[de fr]
      expect(market.countries).to contain_exactly(de, fr)
    end

    it 'silently drops unknown codes' do
      market = build(:market, store: store, countries: [])
      market.country_codes = %w[DE XX FR]
      expect(market.countries).to contain_exactly(de, fr)
    end

    it 'replaces the existing country list (full-set update)' do
      market = build(:market, store: store, countries: [de, fr])
      market.country_codes = %w[IT]
      expect(market.countries).to contain_exactly(italy)
    end

    it 'clears all countries when given an empty array' do
      market = build(:market, store: store, countries: [de])
      market.country_codes = []
      expect(market.countries).to be_empty
    end

    it 'strips blanks and nils' do
      market = build(:market, store: store, countries: [])
      market.country_codes = ['DE', '', nil, 'FR']
      expect(market.countries).to contain_exactly(de, fr)
    end
  end

  describe 'destroy' do
    it 'does not allow destroying the default market' do
      create(:market, store: store)
      market = create(:market, :default, store: store)
      expect(market.can_be_deleted?).to be false
      expect(market.destroy).to be false
      expect(market.reload.deleted_at).to be_nil
      expect(market.errors[:base]).to include(I18n.t('activerecord.errors.models.spree/market.attributes.base.cannot_destroy_default_market'))
    end

    it 'does not allow destroying the only market in a store' do
      market = store.markets.sole
      market.update_column(:default, false)
      expect(market.can_be_deleted?).to be false
      expect(market.destroy).to be false
      expect(market.reload.deleted_at).to be_nil
      expect(market.errors[:base]).to include(I18n.t('activerecord.errors.models.spree/market.attributes.base.cannot_destroy_last_market'))
    end

    it 'allows destroying a non-default market when other markets remain' do
      create(:market, :default, store: store)
      market = create(:market, store: store)
      expect(market.can_be_deleted?).to be true
      expect { market.destroy }.to change { market.reload.deleted_at }.from(nil).to(be_present)
    end

    it 'does not affect markets in other stores when checking for last market' do
      other_store = create(:store)
      create(:market, store: other_store)
      market = store.markets.sole
      market.update_column(:default, false)
      expect(market.destroy).to be false
      expect(market.errors[:base]).to include(I18n.t('activerecord.errors.models.spree/market.attributes.base.cannot_destroy_last_market'))
    end
  end

  describe '#ensure_single_default' do
    it 'clears other default markets when setting default' do
      first = create(:market, :default, store: store)
      second = create(:market, :default, store: store)
      expect(first.reload.default).to be false
      expect(second.reload.default).to be true
    end

    it 'does not affect markets in other stores' do
      other_store = create(:store)
      other_default = create(:market, :default, store: other_store)
      create(:market, :default, store: store)
      expect(other_default.reload.default).to be true
    end
  end

  describe 'price list currency sync' do
    # Created up front: a new store bootstraps a default market of its own,
    # which would otherwise count as an enqueue inside the block.
    before { store }

    it 'enqueues a sync for the store when a market brings a currency' do
      expect { create(:market, store: store, currency: 'EUR') }.
        to have_enqueued_job(Spree::PriceLists::SyncCurrenciesJob).with(store.id)
    end

    it 'enqueues again only when the currency changes' do
      market = create(:market, store: store, currency: 'EUR')

      expect { market.update!(name: 'Europe') }.not_to have_enqueued_job(Spree::PriceLists::SyncCurrenciesJob)
      expect { market.update!(currency: 'GBP') }.to have_enqueued_job(Spree::PriceLists::SyncCurrenciesJob).with(store.id)
    end
  end

  describe '#tax_provider_instance' do
    let(:market) { create(:market, store: store) }

    it 'falls back to the store-wide default when the market names none' do
      expect(market.tax_provider).to be_nil
      expect(market.tax_provider_instance).to be_a(Spree::TaxProvider::Internal)
    end

    it 'builds the engine the market selected' do
      stub_const('SpecMarketProvider', Class.new(Spree::TaxProvider::Base))
      Spree.tax_providers << SpecMarketProvider

      market.update!(tax_provider: 'SpecMarketProvider')

      expect(market.tax_provider_instance).to be_a(SpecMarketProvider)
    ensure
      Spree.tax_providers.delete(SpecMarketProvider)
    end

    it 'stores the class name of a provider named by its shorthand' do
      market.tax_provider = 'internal'

      expect(market.tax_provider).to eq('Spree::TaxProvider::Internal')
    end

    it 'builds a fresh instance per call, providers being stateless' do
      expect(market.tax_provider_instance).not_to equal(market.tax_provider_instance)
    end

    it 'refuses an engine this installation does not have' do
      market.tax_provider = 'MyApp::ImaginaryTaxProvider'

      expect(market).not_to be_valid
      expect(market.errors[:tax_provider]).to be_present
    end
  end

  describe '#stock_locations_shipping_here' do
    let(:store) { @default_store }
    let(:channel) { store.default_channel }
    let(:market) { store.default_market }
    let!(:stock_location) { store.stock_locations.first || create(:stock_location, store: store) }

    before { Spree::DeliveryMethod.update_all(deleted_at: Time.current) }

    it 'is every served location when a delivery method ships anywhere' do
      create(:delivery_method, store: store)

      expect(market.stock_locations_shipping_here(channel)).to include(stock_location)
    end

    it "is a location whose delivery method's zone covers one of the market's countries" do
      zone = create(:delivery_zone, store: store)
      zone.members.create!(member_type: 'country', country_code: market.country_codes.first)
      create(:delivery_method, store: store, delivery_zone: zone)

      expect(market.stock_locations_shipping_here(channel)).to include(stock_location)
    end

    it 'is empty when no delivery method reaches the market' do
      zone = create(:delivery_zone, store: store)
      zone.members.create!(member_type: 'country', country_code: 'JP')
      create(:delivery_method, store: store, delivery_zone: zone)

      expect(market.stock_locations_shipping_here(channel)).to be_empty
    end

    it 'counts store pickup only with a counter in the market' do
      stock_location.update!(pickup_enabled: true)
      create(:pickup_delivery_method, store: store, delivery_profile: store.default_delivery_profile)
      europe = create(:market, store: store, name: 'Europe', currency: 'EUR', countries: [Spree::Country.by_iso('DE')], default_locale: 'de')

      expect(europe.stock_locations_shipping_here(channel)).to be_empty

      stock_location.update_columns(country_code: 'DE')

      expect(europe.stock_locations_shipping_here(channel)).to include(stock_location)
    end

    it "leaves out a pickup counter abroad, unless one of the market's counters accepts its stock" do
      stock_location.update!(pickup_enabled: true)
      stock_location.update_columns(country_code: 'DE')
      counter_abroad = create(:stock_location, store: store, pickup_enabled: true)
      counter_abroad.update_columns(country_code: 'US')
      create(:pickup_delivery_method, store: store, delivery_profile: store.default_delivery_profile)
      europe = create(:market, store: store, name: 'Europe', currency: 'EUR', countries: [Spree::Country.by_iso('DE')], default_locale: 'de')

      expect(europe.stock_locations_shipping_here(channel)).to include(stock_location)
      expect(europe.stock_locations_shipping_here(channel)).not_to include(counter_abroad)

      stock_location.update!(pickup_stock_policy: 'any')

      expect(europe.stock_locations_shipping_here(channel)).to include(counter_abroad)
    end

    it 'leaves out an inactive location' do
      create(:delivery_method, store: store)
      inactive_location = create(:stock_location, store: store, active: false)

      expect(market.stock_locations_shipping_here(channel)).not_to include(inactive_location)
    end

    it "counts a seller's location only for methods offered to sellers" do
      delivery_method = create(:delivery_method, store: store)
      seller_location = create(:stock_location, store: store, seller: create(:seller, store: store))

      expect(market.stock_locations_shipping_here(channel)).not_to include(seller_location)

      delivery_method.update!(available_to_sellers: true)

      expect(market.stock_locations_shipping_here(channel)).to include(seller_location)
    end

    it 'leaves out a location the channel does not serve' do
      create(:delivery_method, store: store)
      other_location = create(:stock_location, store: store)
      channel.channel_stock_locations.create!(stock_location: other_location)

      expect(market.stock_locations_shipping_here(channel)).to eq([other_location])
    end
  end

  # What product feeds regenerate on (docs/plans/6.2-product-feeds.md).
  describe 'events', :events do
    let!(:market) { create(:market, store: store) }
    let(:published) { [] }

    before do
      allow(Spree::Events).to receive(:publish).and_wrap_original do |original, name, *rest|
        published << name
        original.call(name, *rest)
      end
    end

    it 'publishes its lifecycle events' do
      market.update!(supported_locales: %w[en fr])
      market.destroy!

      expect(published).to include('market.updated', 'market.deleted')
    end

    it 'stays silent for a market written while events are off, even when it commits later' do
      Spree::Market.transaction do
        Spree::Events.disable { create(:market, store: store) }
      end

      expect(published).not_to include('market.created')
    end

    it 'is not sent to webhooks' do
      expect(Spree::Events.catalog.webhook?('market.updated')).to be(false)
    end
  end
end
