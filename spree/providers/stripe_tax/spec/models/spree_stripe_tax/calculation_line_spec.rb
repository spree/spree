require 'spec_helper'

RSpec.describe SpreeStripeTax::CalculationLine do
  use_record_fixtures

  def breakdown(reason, amount)
    {
      'amount' => amount,
      'taxability_reason' => reason,
      'jurisdiction' => { 'display_name' => 'Washington', 'level' => 'state', 'country' => 'US', 'state' => 'WA' },
      'tax_rate_details' => { 'percentage_decimal' => '6.5' }
    }
  end

  def response(*entries, amount_tax: entries.sum { |entry| entry['amount'] }, shipping: nil)
    body = {
      'id' => 'taxcalc_1',
      'line_items' => { 'data' => [{ 'reference' => 'li_1', 'amount_tax' => amount_tax, 'tax_behavior' => 'exclusive', 'tax_breakdown' => entries }] }
    }
    body['shipping_cost'] = shipping if shipping
    body
  end

  def lines(body, currency: 'USD')
    described_class.from_response(body, currency: currency)
  end

  def tax_line_attributes(line)
    line.to_tax_line_attributes(item: spree_line_items(:placed), owner: spree_orders(:placed))
  end

  it 'reads one row per jurisdiction, with the rate, the region and the calculation' do
    line = lines(response(breakdown('standard_rated', 650))).sole

    expect(line.amount).to eq(BigDecimal('6.5'))
    expect(line.reference).to eq('li_1')
    expect(tax_line_attributes(line)).to include(
      rate: BigDecimal('0.065'), state_code: 'WA', taxability_reason: 'standard_rated',
      data: { 'stripe_tax' => include('calculation_id' => 'taxcalc_1', 'jurisdiction_level' => 'state') }
    )
  end

  it 'reads the shipping answer as a shipping row' do
    shipping = { 'amount_tax' => 30, 'tax_behavior' => 'exclusive', 'tax_breakdown' => [breakdown('standard_rated', 30)] }

    expect(lines(response(shipping: shipping)).select(&:shipping?).sole.amount_in_minor_units).to eq(30)
  end

  it 'converts a zero-decimal currency without scaling it' do
    expect(lines(response(breakdown('standard_rated', 65)), currency: 'JPY').sole.amount).to eq(65)
  end

  it 'stores a portion of a rate as the rate it is a portion of' do
    line = lines(response(breakdown('portion_standard_rated', 100))).sole

    expect(tax_line_attributes(line)[:taxability_reason]).to eq('standard_rated')
  end

  it 'refuses a supply Stripe could not price' do
    line = lines(response(breakdown('not_supported', 0))).sole

    expect { tax_line_attributes(line) }.to raise_error(Spree::Tax::CalculationRefused)
  end

  it 'refuses a reference that was not in the quote' do
    line = lines(response(breakdown('standard_rated', 650))).sole

    expect { line.matching_item([]) }.to raise_error(Spree::Tax::CalculationRefused, /li_1/)
  end
end
