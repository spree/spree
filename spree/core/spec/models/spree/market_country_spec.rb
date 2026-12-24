require 'spec_helper'

RSpec.describe Spree::MarketCountry, type: :model do
  use_record_fixtures

  describe 'validations' do
    describe '#country_covered_by_shipping_zone' do
      let(:store) { spree_stores(:other) }
      let(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
      end

      context 'when country is in a zone with a shipping method' do
        let(:country) { Spree::Country.by_iso('DE') }
        let!(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 1') }

        before do
          zone.members.create!(member_type: 'country', country_code: country.iso)
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 1',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            delivery_zone: zone
          )
        end

        it 'is valid' do
          market_country = Spree::MarketCountry.new(market: market, country_code: country.iso)
          expect(market_country).to be_valid
        end
      end

      context 'when country has no shipping zone coverage' do
        let(:country) { Spree::Country.by_iso('IT') }

        before do
          market # instantiate first — it needs a method that ships there
          # scope the worldwide methods elsewhere
          elsewhere = Spree::DeliveryZone.create!(name: 'Delivery Zone 2')
          elsewhere.members.create!(member_type: 'country', country_code: Spree::Country.by_iso('ES').iso)
          Spree::DeliveryMethod.find_each { |dm| dm.update!(delivery_zone: elsewhere) if dm.delivery_zone.nil? }
        end

        it 'is invalid' do
          market_country = Spree::MarketCountry.new(market: market, country_code: country.iso)
          expect(market_country).not_to be_valid
          expect(market_country.errors[:country]).to include(/not covered by any shipping zone/)
        end
      end

      context 'when country is in a zone without a shipping method' do
        let(:country) { Spree::Country.by_iso('NL') }
        let!(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 3') }

        before do
          market # instantiate first — it needs a method that ships there
          zone.members.create!(member_type: 'country', country_code: country.iso)
          elsewhere = Spree::DeliveryZone.create!(name: 'Delivery Zone 4')
          elsewhere.members.create!(member_type: 'country', country_code: Spree::Country.by_iso('SE').iso)
          Spree::DeliveryMethod.find_each { |dm| dm.update!(delivery_zone: elsewhere) if dm.delivery_zone.nil? }
        end

        it 'is invalid' do
          market_country = Spree::MarketCountry.new(market: market, country_code: country.iso)
          expect(market_country).not_to be_valid
          expect(market_country.errors[:country]).to include(/not covered by any shipping zone/)
        end
      end

      context 'when country is covered via a state-type zone' do
        let(:country) { Spree::Country.by_iso('DE') }
        let(:state) { country.states.first }
        let!(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 5') }

        before do
          zone.members.create!(member_type: 'state', country_code: state.country_code, state_code: state.abbr)
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 2',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            delivery_zone: zone
          )
        end

        it 'is valid' do
          market_country = Spree::MarketCountry.new(market: market, country_code: country.iso)
          expect(market_country).to be_valid
        end
      end
    end

    describe '#country_unique_per_store' do
      let(:store) { spree_stores(:other) }
      let(:country) { Spree::Country.by_iso('FR') }
      let(:market1) do
        Spree::Market.create!(
          name: 'Market 2',
          currency: 'USD',
          default_locale: 'en',
          store: store,
          countries: [country]
        )
      end

      it 'prevents assigning same country to another market in the same store' do
        market1 # ensure it exists
        market2 = Spree::Market.create!(
          name: 'Market 4',
          currency: 'USD',
          default_locale: 'en',
          store: store,
          countries: [Spree::Country.by_iso('DE')]
        )
        market_country = Spree::MarketCountry.new(market: market2, country_code: country.iso)
        expect(market_country).not_to be_valid
        expect(market_country.errors[:country]).to include(/already assigned to another market/)
      end

      it 'allows same country in markets of different stores' do
        market1 # ensure it exists
        other_store = Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        )
        market2 = Spree::Market.create!(
          name: 'Market 3',
          currency: 'USD',
          default_locale: 'en',
          store: other_store,
          countries: [country]
        )
        expect(market2).to be_valid
      end
    end
  end
end
