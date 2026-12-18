require 'spec_helper'

RSpec.describe SpreeStripeTax::EstimateCacheKey do
  let(:integration) { create(:stripe_tax_integration, :active, store: @default_store) }
  let(:address) { create(:address, city: 'Seattle', state_code: 'WA', country_code: 'US', zipcode: '98109') }
  let(:cart) { create(:cart, store: @default_store, ship_address: address, bill_address: address) }
  let!(:line_item) { create(:line_item, cart: cart, order: nil, price: 100) }
  let(:origin) { create(:stock_location, name: 'Main warehouse', zipcode: '20500') }

  def key(exemptions: [], tax_identifier: nil, tax_inclusive: false, tax_date: Time.utc(2026, 8, 31, 12))
    portion = SpreeStripeTax::OriginGroups::Portion.new(
      item: line_item, quantity: line_item.quantity,
      minor: Spree::Money::Rounding.to_minor_units(line_item.taxable_basis, cart.currency)
    )
    group = SpreeStripeTax::OriginGroups::Group.new(origin: origin.reload, exempt: exemptions.any?, items: [portion])
    described_class.new(
      owner: cart.reload, group: group, integration: integration.reload,
      tax_identifier: tax_identifier, exemptions: exemptions, tax_inclusive: tax_inclusive,
      tax_date: tax_date
    ).key
  end

  it 'is the same for the same quote' do
    expect(key).to eq(key)
  end

  it 'changes with the warehouse address' do
    expect { origin.update!(address1: '2 New Rd') }.to(change { key })
  end

  it 'changes with the customer address' do
    expect { address.update!(zipcode: '98101') }.to(change { key })
  end

  it 'changes when the integration credentials change' do
    expect { integration.update!(preferred_restricted_key: 'rk_test_other', updated_at: 1.minute.from_now) }.to(change { key })
  end

  it 'changes with an exemption' do
    exemption = Spree::TaxExemption.new(reason_code: 'resale', country_code: 'US', state_code: 'WA')

    expect(key(exemptions: [exemption])).not_to eq(key)
  end

  it 'changes with the tax code' do
    expect {
      line_item.variant.update!(tax_category: create(:tax_category, store: @default_store, tax_code: 'txcd_30011000'))
      line_item.save!
    }.to(change { key })
  end

  it 'changes with the quantity and the discounted amount' do
    expect { line_item.update!(quantity: 2) }.to(change { key })
    expect { line_item.update_column(:taxable_adjustment_total, -10) }.to(change { key })
  end

  it 'is the store day, so the same day shares a key' do
    # Stubbed, not saved: the default store is shared. The cart is reloaded,
    # so its store is stubbed on the cart itself.
    allow(@default_store).to receive(:preferred_timezone).and_return('Australia/Sydney')
    allow(cart).to receive(:store).and_return(@default_store)
    evening = Time.utc(2026, 8, 31, 20)

    expect(key(tax_date: evening)).to eq(key(tax_date: evening + 1.hour))
    expect(key(tax_date: evening)).not_to eq(key(tax_date: Time.utc(2026, 8, 31, 10)))
  end

  it 'changes with the buyer tax id and with inclusive pricing' do
    identifier = Spree::TaxIdentifier.new(kind: 'eu_vat', value: 'DE123456789')

    expect(key(tax_identifier: identifier)).not_to eq(key)
    expect(key(tax_inclusive: true)).not_to eq(key)
  end
end
