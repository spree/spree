require 'spec_helper'

RSpec.describe Spree::DigitalLinks::RevokeReturnedJob do
  let(:return_record) { create(:received_return, store: @default_store).tap { |record| record.update!(status: 'refunded') } }
  let(:line) { return_record.return_line_items.first }
  let(:line_item) { line.line_item }
  let!(:links) { create_list(:digital_link, 3, line_item: line_item, digital_asset: create(:digital_asset, variant: line_item.variant)) }

  before { line_item.update_column(:quantity, links.size) }

  it 'revokes one link per credited unit, and a rerun revokes nothing more' do
    described_class.perform_now(return_record)
    revoked = links.map(&:reload).count(&:revoked?)

    described_class.perform_now(return_record)

    expect(revoked).to eq(line.credited_quantity)
    expect(links.map(&:reload).count(&:revoked?)).to eq(revoked)
  end
end
