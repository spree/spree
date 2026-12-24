require 'spec_helper'

module Spree
  describe Spree::PromotionRule, type: :model do
    use_record_fixtures

    it_behaves_like 'type labels'

    class BadTestRule < Spree::PromotionRule; end

    class TestRule < Spree::PromotionRule
      def eligible?
        true
      end
    end

    let!(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago) }

    it 'forces developer to implement eligible? method' do
      expect {
        BadTestRule.new.eligible?(Spree::Order.new(
                                    customer: spree_customers(:jane)
                                  ))
      }.to raise_error(RuntimeError, /eligible\? should be implemented/)
    end

    it 'validates unique rules for a promotion' do
      TestRule.create!(promotion: promotion)

      promotion_rule = TestRule.new(promotion: promotion)
      expect(promotion_rule).not_to be_valid
    end
  end
end
