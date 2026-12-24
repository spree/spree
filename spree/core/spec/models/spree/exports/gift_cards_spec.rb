require 'spec_helper'

RSpec.describe Spree::Exports::GiftCards, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin_user) { spree_admin_users(:admin) }
  let(:export) { described_class.new(store: store, user: admin_user) }

  describe '#records_to_export' do
    context 'when search_params is nil' do
      let!(:gift_card_1) { Spree::GiftCard.create!(amount: 10, store: store) }
      let!(:gift_card_2) { Spree::GiftCard.create!(amount: 10, store: store) }

      it 'includes all gift cards for the store' do
        expect(export.records_to_export).to include(gift_card_1)
        expect(export.records_to_export).to include(gift_card_2)
      end
    end

    context 'when search_params filters by status' do
      let!(:active_gift_card) { Spree::GiftCard.create!(amount: 10, store: store) }
      let!(:redeemed_gift_card) { Spree::GiftCard.create!(store: store, amount: 10, amount_used: 10, status: :redeemed, redeemed_at: Time.current) }
      let(:export) { described_class.new(store: store, user: admin_user, search_params: { active: true }) }

      it 'includes only active gift cards' do
        expect(export.records_to_export).to include(active_gift_card)
        expect(export.records_to_export).not_to include(redeemed_gift_card)
      end
    end
  end

  describe '#csv_headers' do
    let(:base_headers) do
      [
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
    end

    context 'when no custom_fields exist' do
      it 'returns gift card headers' do
        expect(export.csv_headers).to eq(base_headers)
      end
    end

    context 'when custom_fields exist' do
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

      it 'includes custom_field headers' do
        expect(export.csv_headers).to eq(base_headers + ['custom_field.custom.purchase_location'])
      end
    end
  end
end
