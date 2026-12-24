require 'spec_helper'

describe Spree::TaxExemptionCertificate, type: :model do
  use_record_fixtures

  let(:new_record) do
    Spree::TaxExemptionCertificate.new(
      company: Spree::Company.create!(name: 'Acme'),
      tax_exemption_reason: Spree::TaxExemptionReason.create!(name: 'Government', code: 'GOVERNMENT'),
      certificate_number: 'CERT-1'
    )
  end

  it_behaves_like 'metadata'

  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  it 'reaches the store through its company' do
    expect(Spree::TaxExemptionCertificate.create!(
      certificate_number: 'CERT-1',
      tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
      company: company
    ).store).to eq(store)
  end

  it 'starts pending' do
    expect(Spree::TaxExemptionCertificate.create!(
             certificate_number: 'CERT-2',
             tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
             company: company
           )).to be_pending
  end

  describe 'reason' do
    let!(:reason) { Spree::TaxExemptionReason.create!(name: 'Tax Exemption Reason 1', store: store, code: 'G') }

    it "must be one of the company's store's reasons" do
      foreign = Spree::TaxExemptionReason.create!(name: 'Tax Exemption Reason 2', code: 'REASON_2', store: spree_stores(:other))
      certificate = described_class.new(company: company, certificate_number: 'C-1', tax_exemption_reason: foreign)

      expect(certificate).not_to be_valid
      expect(certificate.errors.details[:tax_exemption_reason]).to include(error: :not_offered)
    end

    it 'refuses a retired reason on a new certificate' do
      reason.update!(active: false)

      expect(described_class.new(company: company, certificate_number: 'C-1', tax_exemption_reason: reason)).not_to be_valid
    end

    it 'leaves a certificate valid when its reason is retired later' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-3',
        company: company,
        tax_exemption_reason: reason
      )
      reason.update!(active: false)

      expect(certificate.reload).to be_valid
    end
  end

  describe '.active' do
    it 'includes a verified certificate with no expiry' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-4',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )

      expect(described_class.active).to include(certificate)
    end

    it 'excludes one that has not been verified' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-5',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )

      expect(described_class.active).not_to include(certificate)
    end

    # The date is the fact — no job writes 'expired', so the scope has to be
    # what keeps a lapsed certificate out of resolution.
    it 'excludes a verified certificate whose date has passed' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-6',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        expires_at: 1.day.ago,
        company: company
      )

      expect(certificate).to be_verified
      expect(certificate).to be_lapsed
      expect(described_class.active).not_to include(certificate)
    end

    it 'includes one expiring in the future' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-7',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company,
        expires_at: 1.year.from_now
      )

      expect(described_class.active).to include(certificate)
    end
  end

  describe '.for_address' do
    let(:germany) { Spree::Country.by_iso('DE') }
    let(:berlin) { Spree::State.new(abbr: 'BE', name: 'Berlin', country_code: germany.iso) }
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: germany.iso,
        state_code: berlin.abbr
      )
    end

    it 'matches a certificate naming no jurisdiction' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-8',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )

      expect(described_class.for_address(address)).to include(certificate)
    end

    it 'matches one naming the country' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-9',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company,
        country_code: germany&.iso
      )

      expect(described_class.for_address(address)).to include(certificate)
    end

    it 'matches one naming the exact state' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-10',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company,
        country_code: germany&.iso,
        state_code: berlin&.abbr
      )

      expect(described_class.for_address(address)).to include(certificate)
    end

    it 'excludes one naming another state of the same country' do
      other = Spree::State.new(abbr: 'HH', name: 'Hamburg', country_code: germany.iso)
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-11',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company,
        country_code: germany&.iso,
        state_code: other&.abbr
      )

      expect(described_class.for_address(address)).not_to include(certificate)
    end

    it 'excludes one naming another country' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-12',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company,
        country_code: Spree::Country.by_iso('FR')&.iso
      )

      expect(described_class.for_address(address)).not_to include(certificate)
    end

    # The reason the jurisdiction is a code rather than a country row: an
    # unrecognised code used to resolve to nil, and nil claims every country
    # here — so a typo turned one state's certificate into a worldwide
    # exemption. Writes reject unknown codes now; a stored one — left by
    # registry drift — must still narrow to nothing.
    it 'never matches when the country code is one nothing recognises' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-13',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )
      certificate.update_columns(country_code: 'ZZ')

      expect(described_class.for_address(address)).not_to include(certificate)
    end

    it 'stores the jurisdiction upcased however it was entered' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-14',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company,
        country_code: 'de',
        state_code: 'be'
      )

      expect(certificate.country_code).to eq('DE')
      expect(certificate.state_code).to eq('BE')
    end
  end

  describe 'the attached document' do
    let(:certificate) do
      Spree::TaxExemptionCertificate.new(
        certificate_number: 'CERT-15',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )
    end

    it 'accepts one within the limit' do
      certificate.document.attach(
        io: StringIO.new('a' * 1.kilobyte), filename: 'resale.pdf', content_type: 'application/pdf'
      )

      expect(certificate).to be_valid
    end

    # Bounded because the download action reads the whole blob into memory.
    it 'refuses one over the limit' do
      certificate.document.attach(
        io: StringIO.new('a' * (described_class::MAX_DOCUMENT_SIZE + 1)),
        filename: 'huge.pdf', content_type: 'application/pdf'
      )

      expect(certificate).not_to be_valid
      expect(certificate.errors[:document]).to be_present
    end

    it 'is valid with none — a certificate may be recorded before it is scanned' do
      expect(certificate.document).not_to be_attached
      expect(certificate).to be_valid
    end
  end

  describe '#can_be_deleted?' do
    it 'refuses once verified — revoke instead' do
      expect(Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-16',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      ).can_be_deleted?).to be(false)
    end

    it 'allows a pending one' do
      expect(Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-17',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      ).can_be_deleted?).to be(true)
    end
  end

  it 'is destroyed with its company' do
    Spree::TaxExemptionCertificate.create!(
      certificate_number: 'CERT-18',
      tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
      company: company
    )

    expect { company.destroy }.to change(described_class, :count).by(-1)
  end
end
