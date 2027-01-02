require 'spec_helper'

module Spree
  describe Spree::PromotionRule, type: :model do
    use_record_fixtures

    it_behaves_like 'type labels'

    class BadTestRule < Spree::PromotionRule; end

    it 'forces developer to implement eligible? method' do
      expect {
        BadTestRule.new.eligible?(Spree::Order.new(
                                    customer: spree_customers(:jane)
                                  ))
      }.to raise_error(RuntimeError, /eligible\? should be implemented/)
    end
  end
end
