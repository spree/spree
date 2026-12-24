require 'spec_helper'

RSpec.describe Spree::Exports::CouponCodes do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }
  let(:export) { Spree::Exports::CouponCodes.new(store: store, user: user, format: 'csv') }

  describe '#scope' do
    let!(:promotion) do
      Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-1',
        starts_at: 1.hour.ago,
        store: store,
        multi_codes: true,
        number_of_codes: 1,
        code_prefix: 'SAVE'
      )
    end
    let!(:other_promotion) do
      Spree::Promotion.create!(
        name: 'Promo',
        code: 'CODE-2',
        starts_at: 1.hour.ago,
        store: spree_stores(:other),
        multi_codes: true,
        number_of_codes: 1,
        code_prefix: 'NOPE'
      )
    end

    # Regression: the scope must resolve via the single-store FK on Promotion,
    # not the removed has_many :stores join.
    it 'returns only coupon codes for promotions owned by the export store' do
      expect { export.records_to_export.to_a }.not_to raise_error
      expect(export.records_to_export.map(&:promotion_id).uniq).to eq([promotion.id])
    end
  end
end
