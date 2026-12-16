require 'spec_helper'

RSpec.describe Spree::Imports::Orders, type: :model do
  let(:store) { @default_store }
  let(:product) { create(:product, store: store) }
  let!(:variant) { create(:variant, product: product, sku: 'MUG-1') }
  let!(:other_variant) { create(:variant, product: product, sku: 'MUG-2') }
  let(:stripe) { create(:credit_card_payment_method, store: store) }

  let(:headers) do
    %w[number source_id placed_at email currency payment_status fulfillment_status item_name item_sku
       item_quantity item_price shipping_total total payment_gateway payment_reference tax_name_1 tax_amount_1]
  end
  let(:second_line_quantity) { '1' }
  # Order-level values on each order's first row only, as some exports write them.
  let(:rows) do
    [
      ['#1001', '9001', '2024-01-05 10:00', 'ann@example.com', 'USD', 'paid', 'fulfilled', 'Mug', 'MUG-1', '2', '10', '5', '39',
       'stripe', 'pi_1', 'Sales tax', '2'],
      ['#1001', '', '', '', '', '', '', 'Mug large', 'MUG-2', second_line_quantity, '12', '', '', '', '', '', ''],
      ['#1002', '9002', '2024-01-06 11:00', 'bob@example.com', 'USD', 'paid', 'unfulfilled', 'Mug', 'MUG-1', '1', '10', '0', '10',
       'shopify_payments', '', '', '']
    ]
  end
  let(:csv) { CSV.generate { |out| ([headers] + rows).each { |row| out << row } } }

  let(:import) do
    described_class.new(store: store, user: create(:admin_user), preferred_inline: true).tap do |record|
      record.attachment.attach(io: StringIO.new(csv), filename: 'orders.csv', content_type: 'text/csv')
      record.save!
    end
  end

  before do
    Spree.import_start_mapping_workflow.call(import: import)
    import.reload
  end

  def run_import(gateways = { 'stripe' => stripe.prefixed_id, 'shopify_payments' => described_class::RECORD_ONLY })
    import.update!(payment_gateways: gateways)
    Spree.import_complete_mapping_workflow.call(import: import)
    import.reload
  end

  it 'lists the payment providers the file names and waits until each one is decided' do
    expect(import.scanned_values('payment_gateway')).to eq(%w[shopify_payments stripe])
    expect(import.mapping_done?).to be(false)

    import.update!(payment_gateways: { 'stripe' => described_class::RECORD_ONLY })
    expect(described_class.find(import.id).unmapped_payment_gateways).to eq(['shopify_payments'])
  end

  it 'refuses a payment method from outside the store' do
    import.payment_gateways = { 'stripe' => create(:credit_card_payment_method, store: create(:store)).prefixed_id }

    expect(import).not_to be_valid
  end

  context 'when a line is invalid' do
    let(:second_line_quantity) { '0' }

    it 'fails every row of that order and imports the others' do
      run_import

      first_order_rows = import.rows.where(row_number: [1, 2])
      expect(first_order_rows.pluck(:status).uniq).to eq(['failed'])
      expect(first_order_rows.pluck(:validation_errors).uniq.size).to eq(1)
      expect(Spree::Order.find_by(number: '1001')).to be_nil

      order = Spree::Order.find_by!(number: '1002')
      expect(order).to be_imported
      expect(order.import).to eq(import)
      expect(order.email).to eq('bob@example.com')
      expect(order.payments.sole.payment_method).to be_a(Spree::PaymentMethod::Imported)
    end
  end

  context 'when every line is valid' do
    it 'writes one order per number, reading order values from the first row that has them' do
      run_import

      order = Spree::Order.find_by!(number: '1001')
      expect(import.status).to eq('completed')
      expect(order.line_items.map(&:variant)).to contain_exactly(variant, other_variant)
      expect(order.email).to eq('ann@example.com')
      expect(order.total).to eq(39)
      expect(order.tax_lines.sum(:amount)).to eq(2)
      expect(order.payments.sole).to have_attributes(payment_method: stripe, response_code: 'pi_1')
      expect(order.external_id_for('import')).to eq('9001')
      expect(import.rows.where(row_number: [1, 2]).map(&:item).uniq).to eq([order])
    end
  end

  it 'keeps an import that still has orders from being deleted' do
    run_import

    expect(import.can_be_deleted?).to be(false)
  end

  it 'groups rows by number keeping its case, with or without a leading #' do
    expect(import.group_key(' #SH1001 ')).to eq('SH1001')
    expect(import.group_key('sh1001')).not_to eq(import.group_key('SH1001'))
  end

  describe 'the suggested start for order numbers' do
    def suggestion_after(*numbers)
      numbers.each { |number| create_imported_order(variant: variant, store: store, import: import, order: { number: number }) }
      import.record_completion
      import.suggested_order_number_start
    end

    it 'rounds one above the highest imported number up to the next multiple of 10,000' do
      expect(suggestion_after('1001', '5400')).to eq(10_001)
    end

    it 'keeps a gap when the highest number is just below a multiple' do
      expect(suggestion_after('9950')).to eq(10_001)
    end

    it 'moves a number at a multiple up a whole step' do
      expect(suggestion_after('10000')).to eq(20_001)
    end

    it 'reads the longest run of digits in a number with a prefix or suffix' do
      expect(suggestion_after('SH5400-UK')).to eq(10_001)
    end

    it 'suggests nothing when the counter is already past it' do
      Spree::NumberSequence.advance_to(store: store, resource_type: 'order', value: 20_000)

      expect(suggestion_after('5400')).to be_nil
    end
  end
end
