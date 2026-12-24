require 'spec_helper'

describe 'Digital auto-fulfillment on order completion', type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:digital_profile) { Spree::DeliveryProfiles::Digital.find_or_create_by!(store: store) { |profile| profile.name = 'Digital' } }
  let(:order) { spree_orders(:draft) }

  before do
    variant = spree_variants(:draft_goods)
    variant.product.update!(delivery_profile: digital_profile)
    Spree::DigitalAsset.create!(attachment: attachable_fixture('thinking-cat.jpg'), variant: variant)

    # Route the fulfillment through a digital delivery method so the provider
    # strategy resolves to Digital.
    digital_method = Spree::DeliveryMethod.create!(
      name: 'Download',
      delivery_profile: digital_profile,
      fulfillment_provider: 'Spree::FulfillmentProvider::Digital',
      calculator: Spree::Calculator::Shipping::DigitalDelivery.new(preferred_amount: 0)
    )
    order.fulfillments.each do |fulfillment|
      rate = fulfillment.delivery_rates.create!(delivery_method: digital_method, cost: 0, selected: false)
      fulfillment.delivery_rates.where.not(id: rate.id).update_all(selected: false)
      rate.update!(selected: true)
      fulfillment.reload
    end
  end

  it 'fulfills the digital fulfillment and creates links per quantity on completion' do
    line_item = order.line_items.first
    line_item.update_columns(quantity: 2)
    order.fulfillment_items.update_all(quantity: 2)

    Spree.order_complete_workflow.call(order: order, payment_pending: true)

    fulfillment = order.fulfillments.reload.first
    expect(fulfillment).to be_fulfilled
    expect(line_item.digital_links.reload.count).to eq(2)
    expect(order.reload.fulfillment_status).to eq('fulfilled')
  end

  it 'is idempotent across repeated completion side effects' do
    Spree.order_complete_workflow.call(order: order, payment_pending: true)
    fulfillment = order.fulfillments.reload.first

    expect { fulfillment.provider.create_fulfillment(fulfillment) }.
      not_to change { Spree::DigitalLink.count }
  end
end
