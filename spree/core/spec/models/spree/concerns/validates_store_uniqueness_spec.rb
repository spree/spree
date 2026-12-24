require 'spec_helper'

RSpec.describe Spree::ValidatesStoreUniqueness do
  use_record_fixtures

  describe 'name uniqueness' do
    let!(:existing) { Spree::ReturnReason.create!(name: 'Wrong size') }

    it 'rejects a duplicate name within the same store' do
      duplicate = Spree::ReturnReason.new(store: existing.store, name: 'Wrong size')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:name]).to be_present
    end

    it 'rejects a duplicate that differs only in case' do
      duplicate = Spree::ReturnReason.new(store: existing.store, name: 'WRONG SIZE')

      expect(duplicate).not_to be_valid
    end

    it 'allows the same name in another store' do
      expect(Spree::ReturnReason.new(store: spree_stores(:other), name: 'Wrong size')).to be_valid
    end
  end

  describe 'the scope the value is unique within' do
    it 'checks a move between sellers, not only a rename' do
      seller = spree_sellers(:newcomer)
      Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        name: 'Standard',
        seller: seller
      )
      other = Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        name: 'Standard',
        seller: spree_sellers(:other_newcomer)
      )

      # Same name, different seller until now: moving it collides.
      other.seller = seller

      expect(other).not_to be_valid
      expect(other.errors[:name]).to be_present
    end
  end

  describe 'name normalization' do
    it 'squishes surrounding and repeated whitespace' do
      reason = Spree::ReturnReason.create!(name: '  Wrong   size  ')

      expect(reason.name).to eq('Wrong size')
    end
  end

  describe 'deleting a reason that is in use' do
    let(:reason) { Spree::ReturnReason.create!(name: 'Wrong size') }

    before do
      order = spree_orders(:shipped)
      item = order.fulfillment_items.first
      Spree::Return.create!(
        order: order,
        store: order.store,
        stock_location: spree_stock_locations(:warehouse),
        reason: reason,
        return_line_items: [
          Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)
        ]
      )
    end

    it 'refuses the destroy' do
      expect { reason.destroy }.not_to change(Spree::ReturnReason, :count)
      expect(reason.errors[:base]).to be_present
    end

    it 'reports that it cannot be deleted' do
      expect(reason.can_be_deleted?).to be(false)
    end
  end

  describe 'deleting an unused reason' do
    let!(:reason) { Spree::ReturnReason.create!(name: 'Wrong size') }

    it 'succeeds' do
      expect { reason.destroy }.to change(Spree::ReturnReason, :count).by(-1)
    end

    it 'reports that it can be deleted' do
      expect(reason.can_be_deleted?).to be(true)
    end

    it 'can be renamed' do
      expect(reason.update(name: 'Too small')).to be(true)
    end
  end
end
