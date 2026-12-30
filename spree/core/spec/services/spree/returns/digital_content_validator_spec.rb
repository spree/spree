require 'spec_helper'

RSpec.describe Spree::Returns::DigitalContentValidator do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:shipped) }
  let(:unit) { order.fulfillment_items.first }

  def open_return(created_by: nil)
    Spree::Returns::Create.call(order: order, items: [{ fulfillment_item: unit, quantity: 1 }], created_by: created_by)
  end

  before do
    Spree.hooks.register('returns.create.validate', described_class.name)
    Spree.hooks.register('exchanges.create.validate', described_class.name)
  end

  it 'is registered on the create workflows' do
    expect(Spree.hooks.for('returns.create.validate').map(&:class)).to include(described_class)
    expect(Spree.hooks.for('exchanges.create.validate').map(&:class)).to include(described_class)
  end

  it 'leaves physical goods alone' do
    expect(open_return).to be_success
  end

  context 'when the unit was delivered digitally' do
    before do
      digital = create_delivery_method(
        name: 'Download',
        delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: store) { |profile| profile.name = 'Digital' },
        fulfillment_provider: 'Spree::FulfillmentProvider::Digital',
        calculator: Spree::Calculator::Shipping::DigitalDelivery.new(preferred_amount: 0)
      )
      unit.fulfillment.delivery_rates.update_all(delivery_method_id: digital.id)
    end

    it 'rejects a customer return' do
      result = open_return

      expect(result).to be_failure
      expect(result.error.value.details[:base].first[:error]).to eq(:digital_content)
    end

    it 'lets staff open one anyway' do
      expect(open_return(created_by: spree_admin_users(:admin))).to be_success
    end
  end
end
