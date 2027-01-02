require 'spec_helper'

describe Spree::Tax::ResolveExemptions do
  use_record_fixtures

  let(:order) { spree_orders(:draft) }

  it 'resolves nothing for a consumer sale' do
    result = described_class.call(order: order)

    expect(result).to be_success
    expect(result.value).to eq([])
  end

  context 'for a business customer' do
    let(:store) { @default_store }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    # The purchase points at a division; certificates resolve through its
    # legal entity — the parent company node.
    let(:division) { Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company) }
    let(:germany) { Spree::Country.by_iso('DE') }
    let(:berlin) { Spree::State.new(abbr: 'BE', name: 'Berlin', country_code: germany.iso) }

    before do
      order.update!(company: division,
                    ship_address: create_address(address1: '1 Lovely Street', country_code: germany.iso, state_code: berlin.abbr),
                    bill_address: create_address(address1: '2 Lovely Street', country_code: germany.iso, state_code: berlin.abbr))
    end

    it 'turns an active certificate into a claim' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'DE-RESALE-1',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company,
        country_code: germany.iso,
        state_code: berlin.abbr
      )

      exemption = described_class.call(order: order.reload).value.sole

      expect(exemption.reason_code).to eq('RESALE')
      expect(exemption.reason_name).to eq('Resale')
      expect(exemption.certificate_number).to eq('DE-RESALE-1')
      expect(exemption.country_code).to eq('DE')
      expect(exemption.state_code).to eq('BE')
    end

    # Certificates stay on file but stop applying while the policy says the
    # business may not act commercially.
    it 'resolves nothing while the company is not policy-active' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'DE-RESALE-9',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )

      with_company_activation_policy(inactive: [company]) do
        expect(described_class.call(order: order.reload).value).to eq([])
      end
    end

    # A placed order is history: its tax has to stay explainable, the same
    # way its tax registration is frozen at completion.
    it 'keeps a completed order exempt after the company is deactivated' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'DE-RESALE-8',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )
      order.update_columns(completed_at: Time.current)

      with_company_activation_policy(inactive: [company]) do
        expect(described_class.call(order: order.reload).value.map(&:reason_code)).to eq(['RESALE'])
      end
    end

    it 'returns one entry per certificate' do
      { 'RESALE' => 'Resale', 'GOVERNMENT' => 'Government' }.each do |code, name|
        Spree::TaxExemptionCertificate.create!(
          certificate_number: "DE-#{code}",
          tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: code, name: name),
          status: 'verified',
          verified_at: Time.current,
          company: company
        )
      end

      expect(described_class.call(order: order.reload).value.map(&:reason_code)).
        to contain_exactly('RESALE', 'GOVERNMENT')
    end

    # Recorded before reasons existed and not yet linked by the upgrade step.
    it 'claims with the old code of a certificate not linked to a reason' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-1',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )
      certificate.update_columns(tax_exemption_reason_id: nil, reason_code: 'G')

      expect(described_class.call(order: order.reload).value.sole).to have_attributes(reason_code: 'G', reason_name: nil)
    end

    it 'skips a certificate whose reason is gone, rather than failing' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-2',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )
      certificate.update_columns(tax_exemption_reason_id: certificate.tax_exemption_reason_id.to_i + 1_000, reason_code: nil)

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    it 'ignores a certificate awaiting verification' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-3',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    it 'ignores one whose date has passed' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-4',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        expires_at: 1.day.ago,
        company: company
      )

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    # The sale is taxed at the counter, so that is the jurisdiction a certificate must cover.
    it "claims with the counter's certificate when the customer collects the order" do
      bavaria = Spree::State.new(abbr: 'BY', name: 'Bavaria', country_code: germany.iso)
      counter = create_stock_location(
        name: 'Location 1',
        pickup_enabled: true,
        address1: 'Marienplatz 1',
        city: 'Munich',
        country_code: 'DE',
        state_code: bavaria.abbr,
        zipcode: '80331'
      )
      fulfillment = order.fulfillments.first
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(
        create_delivery_method(
          name: 'Store pickup 1',
          fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
        ),
        true
      )
      order.update_columns(preferred_stock_location_id: counter.id)
      Spree::TaxExemptionCertificate.create!(
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company,
        certificate_number: 'DE-BY-1',
        country_code: 'DE',
        state_code: 'BY'
      )
      Spree::TaxExemptionCertificate.create!(
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company,
        certificate_number: 'DE-BE-1',
        country_code: 'DE',
        state_code: 'BE'
      )

      expect(described_class.call(order: order.reload).value.map(&:certificate_number)).to eq(['DE-BY-1'])
    end

    it 'ignores one held for another jurisdiction' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-7',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company,
        country_code: Spree::Country.by_iso('FR')&.iso
      )

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    # Tax needs a destination before an exemption can be scoped to one.
    it 'resolves nothing before the buyer gives an address' do
      order.update!(ship_address: nil, bill_address: nil)
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-8',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )

      expect(described_class.call(order: order.reload).value).to eq([])
    end
  end

  it 'is the registered seam merchants swap' do
    expect(Spree.tax_resolve_exemptions_service).to eq(described_class)
  end

  context 'when an application swaps the seam' do
    let(:custom_service) do
      Class.new do
        prepend Spree::ServiceModule::Base

        def call(order:)
          success([Spree::TaxExemption.new(reason_code: 'resale', certificate_number: 'CERT-1')])
        end
      end
    end

    before { Spree::Dependencies.tax_resolve_exemptions_service = custom_service }
    after { Spree::Dependencies.tax_resolve_exemptions_service = described_class }

    it 'returns the application entries to the caller' do
      exemptions = Spree.tax_resolve_exemptions_service.new.call(order: order).value

      expect(exemptions.map(&:reason_code)).to eq(['resale'])
    end
  end
end
