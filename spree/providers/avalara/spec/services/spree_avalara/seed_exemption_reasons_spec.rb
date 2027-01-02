require 'spec_helper'

RSpec.describe SpreeAvalara::SeedExemptionReasons do
  let(:store) { @default_store }
  let(:codes) { SpreeAvalara::EntityUseCodes::ALL.keys.excluding('TAXABLE') }

  def seed
    described_class.call(store: store)
  end

  it 'gives the store one reason per entity use code, named after it' do
    result = seed

    expect(store.tax_exemption_reasons.where(code: codes).count).to eq(codes.size)
    expect(store.tax_exemption_reasons.find_by(code: 'M').name).to eq('Educational org (M)')
    expect(store.tax_exemption_reasons.find_by(code: 'TAXABLE')).to be_nil
    expect(result.created).to eq(codes.size)
  end

  it 'keeps the neutral reasons core seeds beside them' do
    store.tax_exemption_reasons.create!(code: 'EDUCATIONAL', name: 'Educational institution')

    seed

    expect(store.tax_exemption_reasons.find_by(code: 'EDUCATIONAL').name).to eq('Educational institution')
  end

  it 'keeps a reason the merchant gave the code or the name' do
    store.tax_exemption_reasons.create!(code: 'G', name: 'Reseller (wholesale)')
    store.tax_exemption_reasons.create!(code: 'MY_RESALE', name: 'Federal gov (A)')

    seed

    expect(store.tax_exemption_reasons.find_by(code: 'G').name).to eq('Reseller (wholesale)')
    expect(store.tax_exemption_reasons.find_by(name: 'Federal gov (A)').code).to eq('MY_RESALE')
  end

  it 'adds nothing the second time' do
    seed

    expect(seed.created).to eq(0)
  end

  it 'moves the educational reason an earlier version filed under N to M, rather than adding M beside it' do
    reason = store.tax_exemption_reasons.create!(code: 'N', name: 'Educational org (N)')

    result = seed

    expect(reason.reload).to have_attributes(code: 'M', name: 'Educational org (M)')
    expect(store.tax_exemption_reasons.where(code: 'M').count).to eq(1)
    expect(store.tax_exemption_reasons.find_by(code: 'N').name).to eq('Local government (N)')
    expect(result.moved).to eq(1)
  end

  it 'leaves the educational reason on N when the store already has an M reason, and says why' do
    reason = store.tax_exemption_reasons.create!(code: 'N', name: 'Educational org (N)')
    store.tax_exemption_reasons.create!(code: 'M', name: 'Schools')

    result = seed

    expect(reason.reload.code).to eq('N')
    expect(result.refusals.sole).to include('left on N')
  end
end
