require 'spec_helper'

RSpec.describe Spree::Addresses::GeocodeAddressJob do
  subject(:geocode_address) { described_class.new.perform(address.id) }

  let(:address) do
    Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      company: 'Company',
      phone: '555-555-0199',
      country_code: usa_country.iso,
      state_code: california_state.abbr,
      address1: '100 California Street',
      city: 'San Francisco',
      zipcode: '94111'
    )
  end

  let(:usa_country) { Spree::Country.by_iso('US') }
  let(:california_state) { Spree::State.new(abbr: 'CA', name: 'California', country_code: usa_country.iso) }

  let(:geocoder_coordinates) { [37.8, -122.4] }

  before do
    allow(Geocoder).to receive(:coordinates).
      with(address.geocoder_address, country: address.country_iso3).
      and_return(geocoder_coordinates)
  end

  it 'geocodes the address' do
    geocode_address

    expect(address.reload.latitude).to be_present
    expect(address.longitude).to be_present
  end

  context 'when the address cannot be geocoded' do
    let(:geocoder_coordinates) { nil }

    it 'handles the error' do
      expect(Rails.error).to receive(:report).with(
        Spree::Addresses::GeocodeAddressError.new("Cannot geocode address ID: #{address.id}"),
        handled: true,
        severity: :warning,
        context: { address_id: address.id },
        source: 'spree.core'
      )

      geocode_address

      expect(address.reload.latitude).to be_nil
      expect(address.longitude).to be_nil
    end
  end
end
