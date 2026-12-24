require 'spec_helper'

describe Spree::TaxExemptionReason, type: :model do
  use_record_fixtures

  let(:new_record) { Spree::TaxExemptionReason.new(name: 'Government', code: 'GOVERNMENT') }

  it_behaves_like 'metadata'

  let(:store) { @default_store }
  let(:reason) { Spree::TaxExemptionReason.create!(name: 'Tax Exemption Reason 1', store: store, code: 'G') }

  it 'keeps codes unique within a store, whatever their case' do
    reason

    expect(Spree::TaxExemptionReason.new(name: 'Tax Exemption Reason 2', store: store, code: ' g ')).not_to be_valid
    expect(Spree::TaxExemptionReason.new(name: 'Tax Exemption Reason 3', store: spree_stores(:other), code: 'G')).to be_valid
  end

  context 'when a certificate records it' do
    let!(:certificate) do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-1',
        company: Spree::Company.create!(name: 'Acme Corp 1', store: store),
        tax_exemption_reason: reason
      )
    end

    it 'can change its code, which the certificate follows' do
      expect(reason.update(code: 'N')).to be(true)
      expect(certificate.reload.tax_exemption_reason.code).to eq('N')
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
