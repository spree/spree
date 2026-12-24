require 'spec_helper'

describe Spree::DeliveryZone, type: :model do
  # A nil zone means "no destination restriction", so orphaning a deleted
  # zone's methods would quietly turn a regional method into a worldwide one.
  describe 'destroying a zone' do
    let(:store) { @default_store }
    let(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 1', store: store) }

    # DeliveryMethod is paranoid, so `exists?` alone would pass even under
    # the old nullify behaviour once anything soft-deleted the row — assert
    # the actual mechanism: the method is soft-deleted, zone link intact.
    it 'takes its delivery methods with it' do
      method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        delivery_zone: zone,
        delivery_origin_group: zone.delivery_origin_group
      )

      zone.destroy

      destroyed = Spree::DeliveryMethod.with_deleted.find(method.id)
      expect(destroyed.deleted_at).to be_present
      expect(destroyed.delivery_zone_id).to eq(zone.id)
    end
  end

  describe '#include?' do
    let(:zone) do
      Spree::DeliveryZone.create!(name: 'Germany').tap do |zone|
        zone.members.create!(member_type: 'country', country_code: 'DE')
      end
    end

    it 'is true when any member matches the address' do
      expect(zone.include?(Spree::Address.new(country_code: 'DE'))).to be(true)
    end

    it 'is false when no member matches' do
      expect(zone.include?(Spree::Address.new(country_code: 'FR'))).to be(false)
    end

    it 'is false for a nil address' do
      expect(zone.include?(nil)).to be(false)
    end

    it 'is false for a zone without members' do
      expect(Spree::DeliveryZone.create!(name: 'Delivery Zone 2').include?(Spree::Address.new(country_code: 'DE'))).to be(false)
    end
  end
end
