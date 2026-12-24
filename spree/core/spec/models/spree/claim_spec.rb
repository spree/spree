require 'spec_helper'

RSpec.describe Spree::Claim do
  use_record_fixtures

  let(:store) { @default_store }

  def new_claim(**attributes)
    order = spree_orders(:shipped)
    line_item = order.line_items.first
    Spree::Claim.new(
      store: store,
      order: order,
      claim_line_items: [
        Spree::ClaimLineItem.new(line_item: line_item, variant: line_item.variant, quantity: 1, refund_amount: line_item.price)
      ],
      **attributes
    )
  end

  it 'generates a prefixed number and starts open' do
    claim = new_claim.tap(&:save!)

    expect(claim.number).to start_with('CLM')
    expect(claim).to be_open
  end

  describe 'reason' do
    # A merchant mid-claim should not be blocked because nobody has curated
    # the vocabulary yet.
    it 'is optional' do
      expect(new_claim(reason: nil).tap(&:save!).reason).to be_nil
    end
  end

  it 'rejects a resolution outside the closed set' do
    expect(new_claim(resolution: 'apologize')).not_to be_valid
  end

  describe Spree::ClaimLineItem do
    let(:claim) { new_claim.tap(&:save!) }
    let(:line) { claim.claim_line_items.first }

    it 'caps a refund at what the customer paid for the units after discounts' do
      line.line_item.update_columns(price: 10, taxable_adjustment_total: -2)

      expect(line.paid_amount).to eq(8)
    end

    it 'sends the original variant when no replacement is named' do
      expect(line.variant_to_send).to eq(line.variant)
    end

    it 'sends the replacement when one is named' do
      replacement = spree_variants(:large_mug)
      line.update!(replacement_variant: replacement)

      expect(line.variant_to_send).to eq(replacement)
    end
  end
end
