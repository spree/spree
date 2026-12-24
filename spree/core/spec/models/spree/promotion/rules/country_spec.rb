require 'spec_helper'

describe Spree::Promotion::Rules::Country, type: :model do
  let!(:store) do
    Spree::Store.create!(
      name: 'Other Store 1',
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      default_locale: 'en',
      default_country: other_country
    )
  end
  let(:rule) { described_class.new }
  let(:order) { Spree::Order.create!(email: 'buyer@example.com', store: store) }
  let(:country) { Spree::Country.by_iso('FR') }
  let(:other_country) { Spree::Country.by_iso('DE') }

  context 'preferred country_code is set' do
    before { rule.preferred_country_code = country.iso }

    it 'is eligible for correct country' do
      allow(order).to receive_message_chain(:ship_address, :country_id) { country.id }
      allow(order).to receive_message_chain(:ship_address, :country_code) { country.iso }

      expect(rule).to be_eligible(order)
      expect(rule.eligibility_errors).to be_empty
    end

    it 'is not eligible for incorrect country' do
      allow(order).to receive_message_chain(:ship_address, :country_id) { other_country.id }
      allow(order).to receive_message_chain(:ship_address, :country_code) { other_country.iso }

      expect(rule).not_to be_eligible(order)

      expect(rule.eligibility_errors.count).to eq(1)
      expect(rule.eligibility_errors.to_hash[:base]).to eq([I18n.t('spree.eligibility_errors.messages.wrong_country')])
    end
  end

  context 'preferred country is not set' do
    it 'is eligible for default country' do
      allow(order).to receive_message_chain(:ship_address, :country_id) { other_country.id }
      allow(order).to receive_message_chain(:ship_address, :country_code) { other_country.iso }

      expect(rule).to be_eligible(order)
    end

    it 'is not eligible for incorrect country' do
      allow(order).to receive_message_chain(:ship_address, :country_id) { country.id }
      allow(order).to receive_message_chain(:ship_address, :country_code) { country.iso }

      expect(rule).not_to be_eligible(order)

      expect(rule.eligibility_errors.count).to eq(1)
      expect(rule.eligibility_errors.to_hash[:base]).to eq([I18n.t('spree.eligibility_errors.messages.wrong_country')])
    end
  end
end
