require 'spec_helper'

describe Spree::TaxExemptionReason, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::TaxExemptionReason.new(name: 'Government', code: 'GOVERNMENT') }

  it_behaves_like 'metadata'

  let(:store) { @default_store }
  let(:reason) { Spree::TaxExemptionReason.create!(name: 'Tax Exemption Reason 1', store: store, code: 'G') }

  context 'when a certificate records it' do
    let!(:certificate) do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-1',
        company: Spree::Company.create!(name: 'Acme Corp 1', store: store),
        tax_exemption_reason: reason
      )
    end

    it 'cannot be deleted' do
      expect(reason.can_be_deleted?).to be(false)
      expect(reason.destroy).to be(false)
      expect(reason.errors.details[:base]).to include(error: :in_use)
    end
  end

  describe '.find_or_create_by_code_or_name!' do
    it 'finds a reason by its code' do
      reason

      expect(store.tax_exemption_reasons.find_or_create_by_code_or_name!(code: 'g', name: 'Resale')).to eq(reason)
    end

    it 'finds a reason by its name' do
      reason.update!(name: 'Resale')

      expect(store.tax_exemption_reasons.find_or_create_by_code_or_name!(code: 'RESALE', name: 'Resale')).to eq(reason)
    end

    it 'finds a reason by its name in another case' do
      reason.update!(name: 'RESALE (wholesale)')

      expect(store.tax_exemption_reasons.find_or_create_by_code_or_name!(code: 'RESALE', name: 'Resale (Wholesale)')).to eq(reason)
    end

    it 'prefers the reason holding the code over one holding the name' do
      reason
      Spree::TaxExemptionReason.create!(store: store, code: 'WHOLESALE', name: 'Resale')

      expect(store.tax_exemption_reasons.find_or_create_by_code_or_name!(code: 'G', name: 'Resale')).to eq(reason)
    end

    it 'creates one when neither is taken' do
      created = store.tax_exemption_reasons.find_or_create_by_code_or_name!(code: 'e', name: 'Educational')

      expect(created).to be_persisted
      expect(created.code).to eq('E')
    end
  end
end
