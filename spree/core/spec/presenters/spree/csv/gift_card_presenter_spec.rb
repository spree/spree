require 'spec_helper'

RSpec.describe Spree::CSV::GiftCardPresenter, type: :model do
  let(:store) { @default_store }
  let(:user) do
    Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'John',
      last_name: 'Doe',
      email: 'john@example.com'
    )
  end
  let(:gift_card) do
    Spree::GiftCard.create!(
      code: 'ABC123',
      amount: 50.00,
      amount_used: 10.00,
      currency: 'USD',
      status: 'active',
      expires_at: Date.new(Time.current.year, 12, 31),
      customer: user,
      store: store
    )
  end
  let(:presenter) { described_class.new(gift_card, store) }

  describe '#call' do
    subject { presenter.call }

    it 'returns the correct CSV data' do
      expect(subject).to be_an(Array)
      expect(subject[0]).to eq('ABC123')           # Code
      expect(subject[4]).to eq('USD')              # Currency
      expect(subject[5]).to eq('active')           # Status
      expect(subject[6]).to eq("#{Time.current.year}-12-31") # Expires At
      expect(subject[7]).to eq('john@example.com') # Customer Email
      expect(subject[8]).to eq('John')             # Customer First Name
      expect(subject[9]).to eq('Doe')              # Customer Last Name
    end

    context 'when gift card has no user' do
      let(:gift_card) { Spree::GiftCard.create!(amount: 10, customer: nil, store: store) }

      it 'returns nil for customer fields' do
        expect(subject[7]).to be_nil  # Customer Email
        expect(subject[8]).to be_nil  # Customer First Name
        expect(subject[9]).to be_nil  # Customer Last Name
      end
    end

    context 'when gift card has no expiration date' do
      let(:gift_card) { Spree::GiftCard.create!(amount: 10, expires_at: nil, store: store) }

      it 'returns nil for expires at' do
        expect(subject[6]).to be_nil  # Expires At
      end
    end
  end

  describe 'HEADERS' do
    it 'has the correct headers' do
      expected_headers = [
        'Code',
        'Amount',
        'Amount Used',
        'Amount Remaining',
        'Currency',
        'Status',
        'Expires At',
        'Customer Email',
        'Customer First Name',
        'Customer Last Name',
        'Created At',
        'Updated At'
      ]
      expect(Spree::CSV::GiftCardPresenter::HEADERS).to eq(expected_headers)
    end
  end

  describe 'custom_fields' do
    let!(:custom_field_definition) do
      Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::GiftCard',
        namespace: 'custom',
        key: 'purchase_location'
      )
    end
    let!(:custom_field) do
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: gift_card,
        custom_field_definition: custom_field_definition,
        value: 'Online Store'
      )
    end

    it 'includes custom_field values at the end of the array' do
      result = presenter.call
      expect(result.last).to eq 'Online Store'
    end

    context 'when gift card has no custom_field value' do
      let(:gift_card_without_custom_field) { Spree::GiftCard.create!(amount: 10, store: store) }
      let(:presenter) { described_class.new(gift_card_without_custom_field, store) }

      it 'returns nil for custom_field' do
        result = presenter.call
        expect(result.last).to be_nil
      end
    end
  end
end
