require 'spec_helper'

RSpec.describe Spree::DigitalAccessSubscriber do
  let(:order) { create(:completed_order_with_totals) }
  let(:line_item) { order.line_items.first }
  let!(:link) { create(:digital_link, line_item: line_item, digital_asset: create(:digital_asset, variant: line_item.variant)) }

  # A product in a completed order cannot be destroyed, so the variant is
  # soft-deleted directly.
  it 'revokes downloads of a variant deleted since the sale' do
    line_item.variant.update_column(:deleted_at, Time.current)

    described_class.new.call(Spree::Event.new(name: 'order.refunded', payload: { 'id' => order.prefixed_id }))

    expect(link.reload).to be_revoked
  end

  it 'revokes the downloads of a fully refunded order' do
    described_class.new.call(Spree::Event.new(name: 'order.refunded', payload: { 'id' => order.prefixed_id }))

    expect(link.reload).to be_revoked
  end
end
