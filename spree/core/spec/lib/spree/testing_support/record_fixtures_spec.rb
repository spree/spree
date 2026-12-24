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

  it 'gives a new record a higher id than the fixtures' do
    highest_id = Spree::Product.maximum(:id)
    product = Spree::Product.create!(name: 'Teapot', store: @default_store)

    expect(product.id).to be > highest_id
    expect(Spree::Product.last).to eq(product)
  end

  it 'finds one record, several or all of them by label' do
    expect(spree_stores(:other)).to be_a(Spree::Store)
    expect(spree_orders(:draft, :placed)).to eq([spree_orders(:draft), spree_orders(:placed)])
    expect(spree_orders).to match_array(Spree::Order.all)
    expect { spree_orders(:missing) }.to raise_error(ArgumentError, /No fixture named missing/)
  end
end
