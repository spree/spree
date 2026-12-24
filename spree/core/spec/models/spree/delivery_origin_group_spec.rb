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
    let!(:other_group) { Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'US') }

    it 'takes its zones with it' do
      zone = Spree::DeliveryZone.create!(
        name: 'Delivery Zone 1',
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group
      )

      expect { group.destroy }.to change { Spree::DeliveryZone.exists?(zone.id) }.from(true).to(false)
    end

    it 'takes its methods with it' do
      method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group
      )

      expect { group.destroy }.to change { Spree::DeliveryMethod.exists?(method.id) }.from(true).to(false)
    end

    # The zone cascade runs too, so a method inside a zone inside the group
    # goes exactly once rather than being orphaned midway.
    it 'takes methods held inside its zones' do
      zone = Spree::DeliveryZone.create!(
        name: 'Delivery Zone 2',
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group
      )
      method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 2',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        delivery_profile: profile,
        delivery_origin_group: group,
        delivery_zone: zone
      )

      group.destroy

      expect(Spree::DeliveryMethod.exists?(method.id)).to be false
      expect(Spree::DeliveryZone.exists?(zone.id)).to be false
    end

    it 'leaves other groups alone' do
      other_zone = Spree::DeliveryZone.create!(
        name: 'Delivery Zone 3',
        store: store,
        delivery_profile: profile,
        delivery_origin_group: other_group
      )

      group.destroy

      expect(Spree::DeliveryZone.exists?(other_zone.id)).to be true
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
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 3',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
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
      expect(group.covers_location?(Spree::StockLocation.create!(
                                      name: 'Location 1',
                                      country_code: 'US',
                                      state_code: 'NY',
                                      active: true,
                                      backorderable_default: true,
                                      propagate_all_variants: false,
                                      store: store
                                    ))).to be true
    end

    context 'when the operator narrowed the group to particular warehouses' do
      let(:named_location) do
        Spree::StockLocation.create!(
          name: 'Location 2',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: store
        )
      end

      before { group.stock_locations << named_location }

      it 'covers the warehouse it names' do
        expect(group.covers_location?(named_location)).to be true
      end

      it 'leaves out a warehouse it does not name' do
        expect(group.covers_location?(Spree::StockLocation.create!(
                                        name: 'Location 3',
                                        country_code: 'US',
                                        state_code: 'NY',
                                        active: true,
                                        backorderable_default: true,
                                        propagate_all_variants: false,
                                        store: store
                                      ))).to be false
      end

      # The member list narrows the marketplace's own warehouses and says
      # nothing about where a seller keeps stock — reading it as a store-wide
      # allowlist would make every seller's inventory unallocatable
      # (docs/plans/6.0-multi-vendor-marketplace.md, Decision 13).
      it "still covers a seller's own warehouse" do
        seller_location = Spree::StockLocation.create!(
          name: 'Location 4',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: store,
          seller: spree_sellers(:newcomer)
        )

        expect(group.covers_location?(seller_location)).to be true
      end
    end
  end

  describe '#stock_locations' do
    let(:group) { Spree::DeliveryOriginGroup.create!(delivery_profile: profile, name: 'EU') }
    let(:warehouse) do
      Spree::StockLocation.create!(
        name: 'Location 5',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store
      )
    end
    let(:shop) do
      Spree::StockLocation.create!(
        name: 'Location 6',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store
      )
    end

    it 'destroys only the join row, never the stock location itself' do
      group.stock_locations = [warehouse, shop]

      expect { group.stock_locations = [warehouse] }.
        to change { group.delivery_origin_group_locations.reload.count }.from(2).to(1)

      expect(shop.reload).to be_persisted
      expect(shop.deleted_at).to be_nil
      expect(Spree::StockLocation.where(id: [warehouse.id, shop.id]).count).to eq(2)
    end

    it 'leaves the stock locations behind when the group is destroyed' do
      group.stock_locations = [warehouse, shop]

      expect { group.destroy! }.
        to change { Spree::DeliveryOriginGroupLocation.where(delivery_origin_group_id: group.id).count }.from(2).to(0)

      expect(Spree::StockLocation.where(id: [warehouse.id, shop.id]).count).to eq(2)
      expect([warehouse, shop].map { |location| location.reload.deleted_at }).to all(be_nil)
    end
  end
end
