require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::SavedCard, type: :service do
  subject(:processor) { described_class.new(row) }

  let(:store) { @default_store }
  let(:payment_method) { create(:credit_card_payment_method, store: store) }
  let(:import) { create(:saved_cards_import, store: store, payment_method: payment_method) }
  let(:customer) { create(:customer, email: 'jane@example.com') }
  let(:row) { create(:import_row, import: import, data: row_data.to_json) }
  let(:row_data) do
    {
      'email' => 'Jane@Example.com',
      'customer_profile_id' => "BGS-CUS-#{customer.id}",
      'payment_profile_id' => "BGS-CARD-#{customer.id}",
      'brand' => 'Visa',
      'last_digits' => '1111',
      'month' => '12',
      'year' => (Time.current.year + 3).to_s.last(2),
      'default' => 'yes'
    }
  end

  before { Spree.import_start_mapping_workflow.call(import: import) }

  it 'links the card the provider confirms, with the details from its answer' do
    card = processor.process!

    expect(card).to be_persisted
    expect(card).to have_attributes(
      customer: customer, payment_method: payment_method, import_id: import.id, default: true,
      gateway_customer_profile_id: "BGS-CUS-#{customer.id}", gateway_payment_profile_id: "BGS-CARD-#{customer.id}",
      last_digits: '1111', month: 12, year: Time.current.year + 3, cc_type: 'visa'
    )
    expect(payment_method.gateway_customers.find_by!(customer: customer).profile_id).to eq("BGS-CUS-#{customer.id}")
  end

  it 'answers the card already linked on a re-run' do
    first = processor.process!

    expect(described_class.new(create(:import_row, import: import, data: row_data.to_json)).process!).to eq(first)
    expect(customer.credit_cards.count).to eq(1)
  end

  it "refuses another customer's card" do
    other = create(:customer, email: 'other@example.com')
    row_data.merge!('customer_profile_id' => "BGS-CUS-#{other.id}", 'payment_profile_id' => "BGS-CARD-#{other.id}")

    expect { processor.process! }.to raise_error(ArgumentError, I18n.t('spree.saved_cards_import.email_mismatch'))
    expect(Spree::CreditCard.count).to eq(0)
  end

  it 'refuses a card the provider does not confirm for that customer' do
    other = create(:customer)
    row_data['payment_profile_id'] = "BGS-CARD-#{other.id}"

    expect { processor.process! }.to raise_error(ArgumentError, I18n.t('spree.saved_cards_import.not_confirmed'))
  end

  it 'refuses a row whose stated details disagree with the provider' do
    row_data.merge!('last_digits' => '4242', 'brand' => 'Mastercard')

    expect { processor.process! }.to raise_error(ArgumentError, /brand, last_digits/)
  end

  it 'refuses a row whose card number was removed' do
    row_data['payment_profile_id'] = Spree::Imports::SavedCards::REDACTED

    expect { processor.process! }.to raise_error(ArgumentError, I18n.t('spree.saved_cards_import.card_number_removed'))
  end

  it 'refuses a row with no customer of that email' do
    customer
    row_data.merge!('email' => 'nobody@example.com', 'brand' => nil, 'last_digits' => nil, 'month' => nil, 'year' => nil)
    allow(payment_method).to receive(:verify_saved_card).and_return(
      Spree::PaymentMethods::ProviderCard.new(payment_profile_id: 'pm_1', customer_profile_id: row_data['customer_profile_id'],
                                              customer_email: 'nobody@example.com')
    )
    allow(import).to receive(:payment_method).and_return(payment_method)

    expect { processor.process! }.to raise_error(ArgumentError, I18n.t('spree.saved_cards_import.no_customer'))
  end

  it 'refuses a row for an account that signed up after the provider customer was created' do
    allow(payment_method).to receive(:verify_saved_card).and_return(
      Spree::PaymentMethods::ProviderCard.new(payment_profile_id: row_data['payment_profile_id'],
                                              customer_profile_id: row_data['customer_profile_id'],
                                              customer_email: 'jane@example.com', customer_created_at: 1.day.ago,
                                              brand: 'visa', last_digits: '1111', month: 12, year: Time.current.year + 3)
    )
    allow(import).to receive(:payment_method).and_return(payment_method)

    expect { processor.process! }.to raise_error(ArgumentError, I18n.t('spree.saved_cards_import.unverified_account'))
    expect(Spree::CreditCard.count).to eq(0)
  end

  it 'refuses a row holding a value the import could not store' do
    row_data['month'] = Spree::Imports::SavedCards::INVALID

    expect { processor.process! }.to raise_error(ArgumentError, /month/)
  end
end
