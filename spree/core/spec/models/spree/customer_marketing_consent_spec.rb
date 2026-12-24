require 'spec_helper'

RSpec.describe 'Spree::Customer marketing consent' do
  let(:customer) do
    Spree.customer_class.create!(
      email: 'customer1@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      accepts_email_marketing: false
    )
  end

  it 'records when consent was given' do
    stamped_at = customer.email_marketing_consent_updated_at

    travel(1.hour) do
      customer.update!(accepts_email_marketing: true)
    end

    expect(customer.email_marketing_consent_updated_at).to be > stamped_at
  end

  it 'records when it was withdrawn' do
    customer.update!(accepts_email_marketing: true)
    given_at = customer.email_marketing_consent_updated_at

    travel(1.hour) do
      customer.update!(accepts_email_marketing: false)
    end

    expect(customer.email_marketing_consent_updated_at).to be > given_at
  end

  it 'stamps the decision made at sign-up' do
    expect(customer.email_marketing_consent_updated_at).to be_present
  end

  it 'notes where the person agreed' do
    customer.consent_source = Spree::ConsentRecord::CHECKOUT
    customer.update!(accepts_email_marketing: true)

    expect(customer.email_marketing_consent_source).to eq(Spree::ConsentRecord::CHECKOUT)
  end

  # Naming a source nobody supplied would be evidence of a gesture that never
  # happened: a CSV import and an unsubscribe both land here, and neither is
  # somebody visiting their profile and clicking.
  it 'records an unknown source when nothing said where the change came from' do
    customer.update!(accepts_email_marketing: true)

    expect(customer.email_marketing_consent_source).to eq(Spree::ConsentRecord::UNKNOWN)
  end

  it 'leaves the timestamp alone when the flag did not move' do
    customer.update!(accepts_email_marketing: true)
    stamped_at = customer.email_marketing_consent_updated_at

    customer.update!(first_name: 'Changed')

    expect(customer.reload.email_marketing_consent_updated_at).to eq(stamped_at)
  end

  describe '#scramble_email_and_names' do
    it 'is deprecated in favour of the anonymizer' do
      expect(Spree::Deprecation).to receive(:warn).at_least(:once)

      customer.scramble_email_and_names
    end

    it 'still erases the customer' do
      allow(Spree::Deprecation).to receive(:warn)

      customer.scramble_email_and_names

      expect(customer.reload.anonymized_at).to be_present
    end
  end
end
