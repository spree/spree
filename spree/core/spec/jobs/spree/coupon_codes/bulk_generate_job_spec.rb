require 'spec_helper'

module Spree
  module CouponCodes
    describe BulkGenerateJob, type: :job do
      let!(:promotion) do
        Spree::Promotion.create!(
          name: 'Promo',
          code: 'CODE-1',
          starts_at: 1.hour.ago,
          multi_codes: true,
          kind: :coupon_code,
          number_of_codes: 1000
        )
      end
      let(:quantity) { 1000 }

      describe '#perform' do
        subject(:perform_job) { described_class.perform_now(promotion.id, quantity) }

        it 'generates coupon codes' do
          expect { subject }.to change(Spree::CouponCode, :count).by(1000)
        end
      end
    end
  end
end
