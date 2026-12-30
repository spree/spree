require 'spec_helper'

# Checks every entry of config/tracking_carriers.yml against the rules in its
# header, so a carrier can be added as data alone.
RSpec.describe 'Spree.tracking_carriers' do
  let(:carriers) { Spree.tracking_carriers }

  it 'gives every carrier a name and an https tracking page that takes the number' do
    carriers.each do |slug, carrier|
      expect(slug).to match(/\A[a-z0-9]+(_[a-z0-9]+)*\z/), "#{slug} is not snake_case"
      expect(carrier[:name]).to be_present, "#{slug} has no name"
      expect(carrier[:name]).not_to match(/[()]/), "#{slug} has a country in its name; use the country key"
      expect(carrier[:url]).to start_with('https://'), "#{slug} is not an https link"
      expect(carrier[:url].scan(':tracking').size).to eq(1), "#{slug} needs exactly one :tracking placeholder"
      expect(carrier.keys - %i[name url country national_post]).to be_empty, "#{slug} has an unknown key"
    end
  end

  it 'names countries by their ISO code' do
    carriers.each do |slug, carrier|
      next unless carrier.key?(:country)

      # YAML reads a bare NO as false, so Norway has to be quoted.
      expect(carrier[:country]).to be_a(String), "#{slug} needs its country code in quotes"
      expect(ISO3166::Country[carrier[:country]]).to be_present, "#{slug} has an unknown country #{carrier[:country]}"
      expect(carrier[:country]).to eq(carrier[:country].upcase), "#{slug} needs an upper-case country code"
    end
  end

  # Two entries with the same name and country cannot be told apart in the
  # carrier picker.
  it 'lists each brand once per country' do
    pairs = carriers.values.map { |carrier| carrier.values_at(:name, :country) }

    expect(pairs).to eq(pairs.uniq)
  end

  it 'has one postal operator per country' do
    countries = carriers.values.select { |carrier| carrier[:national_post] }.pluck(:country)

    expect(countries).to all(be_present)
    expect(countries).to eq(countries.uniq)
  end
end
