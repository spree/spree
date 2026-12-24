require 'spec_helper'

# Fixtures skip validations and callbacks, so nothing else notices when one
# stops being a record the application could have written.
describe Spree::TestingSupport::RecordFixtures do
  use_record_fixtures

  Spree::TestingSupport::RecordFixtures::SETS.each do |set|
    it "holds valid records in #{set}" do
      records = set.camelize.singularize.constantize.all.to_a

      expect(records).not_to be_empty
      expect(records.reject(&:valid?).map { |record| [record, record.errors.full_messages] }).to be_empty
    end
  end

  it 'holds orders and carts whose totals survive a recalculation' do
    [*Spree::Order.all, *Spree::Cart.all].each do |record|
      totals = record.slice(:item_total, :delivery_total, :total, :payment_total, :total_quantity)
      record.recalculate_totals!

      expect(record.reload.slice(*totals.keys)).to eq(totals), record.to_param
    end
  end
end
