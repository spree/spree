require 'spec_helper'

describe Spree::DeliveryZoneMember, type: :model do
  let(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 1') }
  let(:germany) { Spree::Country.by_iso('DE') }
  let(:uk) { Spree::Country.by_iso('GB') }

  def address_in(country, **attributes)
    Spree::Address.new(country_code: country.iso, **attributes)
  end

  describe '#match?' do
    context 'country member' do
      let(:member) { described_class.create!(delivery_zone: zone, member_type: 'country', country_code: germany.iso) }

      it 'matches addresses in the country and rejects others' do
        expect(member.match?(address_in(germany))).to be(true)
        expect(member.match?(address_in(uk))).to be(false)
      end
    end

    context 'state member' do
      let(:state) { germany.states.find { |state| state.abbr == 'BE' } }
      let(:member) { described_class.create!(delivery_zone: zone, member_type: 'state', country_code: state.country_code, state_code: state.abbr) }

      it 'matches addresses in the state and rejects others' do
        expect(member.match?(address_in(germany, state_code: state.abbr))).to be(true)
        expect(member.match?(address_in(germany, state_code: 'BY'))).to be(false)
      end
    end

    context 'postal prefix member' do
      let(:member) do
        described_class.create!(delivery_zone: zone, member_type: 'postal_code', country_code: uk.iso, postal_code_prefix: 'sw1')
      end

      it 'matches normalized zipcodes by prefix, scoped to the country' do
        expect(member.match?(address_in(uk, zipcode: 'SW1A 1AA'))).to be(true)
        expect(member.match?(address_in(uk, zipcode: 'EC1A 1BB'))).to be(false)
        expect(member.match?(address_in(germany, zipcode: 'SW1A 1AA'))).to be(false)
      end
    end

    context 'postal range member' do
      let(:member) do
        described_class.create!(delivery_zone: zone, member_type: 'postal_code', country_code: germany.iso, postal_code_from: '10115',
                                postal_code_to: '10999')
      end

      it 'matches zipcodes inside the range, scoped to the country' do
        expect(member.match?(address_in(germany, zipcode: '10 405'))).to be(true)
        expect(member.match?(address_in(germany, zipcode: '11011'))).to be(false)
        expect(member.match?(address_in(germany, zipcode: ''))).to be(false)
      end
    end
  end

  describe 'postal member validation' do
    it 'normalizes prefix and range bounds on save' do
      member = described_class.create!(delivery_zone: zone, member_type: 'postal_code', country_code: uk.iso, postal_code_prefix: ' sw1-a ')

      expect(member.postal_code_prefix).to eq('SW1A')
    end

    it 'rejects a prefix combined with a range' do
      member = described_class.new(delivery_zone: zone, member_type: 'postal_code', country_code: germany.iso, postal_code_prefix: '10',
                                   postal_code_from: '10115', postal_code_to: '10999')

      expect(member).not_to be_valid
      expect(member.errors[:postal_code_prefix]).to be_present
    end

    it 'requires a prefix or a complete range' do
      member = described_class.new(delivery_zone: zone, member_type: 'postal_code', country_code: germany.iso, postal_code_from: '10115')

      expect(member).not_to be_valid
      expect(member.errors[:base]).to be_present
    end

    it 'rejects ranges for countries outside the numeric-postal allowlist' do
      member = described_class.new(delivery_zone: zone, member_type: 'postal_code', country_code: uk.iso, postal_code_from: '10115',
                                   postal_code_to: '10999')

      expect(member).not_to be_valid
      expect(member.errors[:base]).to be_present
    end

    it 'allows prefixes for any country' do
      member = described_class.new(delivery_zone: zone, member_type: 'postal_code', country_code: uk.iso, postal_code_prefix: 'SW1')

      expect(member).to be_valid
    end

    it 'rejects an inverted range' do
      member = described_class.new(delivery_zone: zone, member_type: 'postal_code', country_code: germany.iso, postal_code_from: '10999',
                                   postal_code_to: '10115')

      expect(member).not_to be_valid
      expect(member.errors[:postal_code_to]).to be_present
    end
  end
end
