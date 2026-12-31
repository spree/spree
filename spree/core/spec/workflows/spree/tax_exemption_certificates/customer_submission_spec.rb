require 'spec_helper'

# What members and staff may do to the same certificate at the same moment.
RSpec.describe 'an exemption certificate a member sent' do
  use_record_fixtures

  let(:company) { Spree::Company.create!(name: 'Acme', store: @default_store) }
  let(:reason) { @default_store.tax_exemption_reasons.find_or_create_by!(code: 'RESALE') { |record| record.name = 'Resale' } }
  let(:certificate) do
    company.tax_exemption_certificates.create!(
      certificate_number: 'TX-1', tax_exemption_reason: reason, submitted_by_customer: true, submitted_by: spree_customers(:jane)
    )
  end
  let(:stale) { Spree::TaxExemptionCertificate.find(certificate.id) }

  before { stale }

  it 'cannot be withdrawn once staff accepted it' do
    Spree::TaxExemptionCertificates::Verify.call(certificate: certificate)

    expect(Spree::TaxExemptionCertificates::Withdraw.call(certificate: stale)).to be_failure
    expect(certificate.reload).to be_verified
  end

  it 'cannot be accepted once it was withdrawn' do
    Spree::TaxExemptionCertificates::Withdraw.call(certificate: certificate)

    expect { Spree::TaxExemptionCertificates::Verify.call(certificate: stale) }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it 'is not accepted when a colleague revoked it while the validate hook ran' do
    revoke = ->(_flow) { certificate.update!(status: 'revoked') }
    Spree.hooks.register('tax_exemption_certificates.verify.validate', revoke)

    expect(Spree::TaxExemptionCertificates::Verify.call(certificate: stale)).to be_failure
    expect(certificate.reload).to be_revoked
  ensure
    Spree.hooks.unregister('tax_exemption_certificates.verify.validate', revoke)
  end

  it 'publishes a revocation once', :events do
    allow(Spree::Events).to receive(:publish)

    2.times { expect(Spree::TaxExemptionCertificates::Revoke.call(certificate: certificate)).to be_success }

    expect(Spree::Events).to have_received(:publish).with('tax_exemption_certificate.revoked', any_args).once
  end

  it 'still counts as sent by the company once its sender is erased' do
    spree_customers(:jane).then { |customer| Spree::Customers::Anonymize.call(customer: customer) }

    expect(certificate.reload).to have_attributes(submitted_by_id: nil, submitted_by_customer: true)
  end

  it 'holds through the end of its last day where the store is' do
    allow_any_instance_of(Spree::Store).to receive(:preferred_timezone).and_return('America/Los_Angeles')

    %w[2027-12-31 2027/12/31].each do |last_day|
      sent = Spree::TaxExemptionCertificates::Submit.call(
        company: company, customer: spree_customers(:jane),
        attributes: { certificate_number: 'TX-2', tax_exemption_reason: reason, issued_at: '2026-01-15', expires_at: last_day }
      ).value

      expect(sent.expires_at).to be_within(1.second).of(Time.utc(2028, 1, 1, 7, 59, 59))
      expect(sent.issued_at).to eq(Time.utc(2026, 1, 15, 8))
    end
  end

  it 'is refused with a date that does not exist, instead of never expiring' do
    [[:issued_at, 'soon'], [:issued_at, 'monday'], [:expires_at, '2027-02-30'], [:expires_at, '2027-02-30T00:00:00Z']].each do |name, value|
      sent = Spree::TaxExemptionCertificates::Submit.call(
        company: company, customer: spree_customers(:jane),
        attributes: { certificate_number: 'TX-2', tax_exemption_reason: reason, name => value }
      )

      expect(sent).to be_failure
      expect(sent.error.value).to be_of_kind(name, :invalid)
    end
    expect(Spree::TaxExemptionCertificate.where(certificate_number: 'TX-2')).to be_empty
  end

  it 'finds companies with one waiting for review' do
    other = Spree::Company.create!(name: 'Other', store: @default_store)

    # As a request asks: Ransack drops a flag it casts to false itself.
    expect(Spree::Company.ransack(with_certificates_awaiting_review: 'true').result).to contain_exactly(company)
    without = Spree::Company.ransack(with_certificates_awaiting_review: 'false').result
    expect(without).to include(other)
    expect(without).not_to include(company)
  end

  it 'leaves staff free to attach any file' do
    added = company.tax_exemption_certificates.new(certificate_number: 'TX-2', tax_exemption_reason: reason)
    added.document.attach(io: StringIO.new('PK plain text'), filename: 'note.txt', content_type: 'text/plain')

    expect(added).to be_valid
  end
end
