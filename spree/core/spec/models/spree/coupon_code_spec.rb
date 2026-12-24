require 'spec_helper'

RSpec.describe Spree::CouponCode, type: :model do
  let!(:promotion) do
    Spree::Promotion.create!(
      name: 'Promo',
      code: 'CODE-1',
      starts_at: 1.hour.ago,
      multi_codes: true,
      number_of_codes: 1
    )
  end
  let(:coupon_code) { Spree::CouponCode.create!(code: 'PROMO1', promotion: promotion) }

  describe 'validations' do
    describe 'code' do
      it 'validates uniqueness' do
        other_coupon_code = promotion.coupon_codes.last

        coupon_code.code = other_coupon_code.code
        expect(coupon_code).not_to be_valid
        expect(coupon_code.errors.full_messages).to include('Code has already been taken')

        other_coupon_code.destroy
        expect(coupon_code).to be_valid
      end
    end
  end
end
