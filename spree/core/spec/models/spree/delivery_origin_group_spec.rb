require 'spec_helper'

describe Spree::DeliveryOriginGroup, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:profile) { Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 1', store: store) }

  # The dashboard nests zones and methods inside their group, and a merchant
  # reads that as containment: deleting the group takes what it holds rather
  # than demanding the contents be emptied by hand first.
  describe 'destroying a group' do
    let!(:group) { Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'EU') }

    # The zone cascade runs too, so a method inside a zone inside the group
    # goes exactly once rather than being orphaned midway.
    it 'takes methods held inside its zones' do
      zone = Spree::DeliveryZone.create!(
        name: 'Delivery Zone 2',
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group
      )
      method = create_delivery_method(
        name: 'UPS Ground 2',
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group,
        delivery_zone: zone
      )

      group.destroy

      expect(Spree::DeliveryMethod.exists?(method.id)).to be false
      expect(Spree::DeliveryZone.exists?(zone.id)).to be false
    end
  end

  describe '#can_be_deleted?' do
    # Delivery has to live somewhere, so the profile's last group stays put.
    it 'is false for the only group in a profile' do
      group = profile.delivery_origin_groups.first || Spree::DeliveryOriginGroup.create!(delivery_profile: profile)
      profile.delivery_origin_groups.where.not(id: group.id).destroy_all

      expect(group.reload.can_be_deleted?).to be false
    end

    it 'is true once the profile has another group' do
      group = Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'EU')
      Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'US')

      expect(group.can_be_deleted?).to be true
    end

    # Occupancy no longer blocks deletion — the contents cascade.
    it 'is true even while holding zones and methods' do
      group = Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'EU')
      Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'US')
      Spree::DeliveryZone.create!(name: 'Delivery Zone 4', store: store, delivery_profile: profile, delivery_origin_group: group)
      create_delivery_method(
        name: 'UPS Ground 3',
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group
      )

      expect(group.can_be_deleted?).to be true
    end
  end
  describe '#covers_location?' do
    let(:group) { Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'EU') }

    it 'covers every location when the operator narrowed nothing' do
      expect(group.covers_location?(create_stock_location(name: 'Location 1', store: store))).to be true
    end

    context 'when the operator narrowed the group to particular warehouses' do
      let(:named_location) { create_stock_location(name: 'Location 2', store: store) }

      before { group.stock_locations << named_location }

      it 'covers the warehouse it names' do
        expect(group.covers_location?(named_location)).to be true
      end

      it 'leaves out a warehouse it does not name' do
        expect(group.covers_location?(create_stock_location(name: 'Location 3', store: store))).to be false
      end

      # The member list narrows the marketplace's own warehouses and says
      # nothing about where a seller keeps stock — reading it as a store-wide
      # allowlist would make every seller's inventory unallocatable
      # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
      it "still covers a seller's own warehouse" do
        seller_location = create_stock_location(name: 'Location 4', store: store, seller: spree_sellers(:newcomer))

        expect(group.covers_location?(seller_location)).to be true
      end
    end
  end
end
