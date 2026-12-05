require 'spec_helper'

module Spree
  describe SubscriptionItem, type: :model do
    let(:subscription) { create(:subscription) }

    it 'carries a subitem prefixed id' do
      expect(create(:subscription_item, subscription: subscription).prefixed_id).to start_with('subitem_')
    end

    it 'refuses an item in another currency or from another store' do
      item = build(:subscription_item, subscription: subscription, currency: 'XYZ',
                                       variant: create(:product, store: create(:store)).default_variant)

      expect(item).not_to be_valid
      expect(item.errors.attribute_names).to include(:currency, :variant)
    end
  end
end
