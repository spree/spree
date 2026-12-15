require 'spec_helper'

describe Spree::Tax::ResolveExemptions do
  let(:order) { create(:order_with_line_items, line_items_count: 1) }

  it 'resolves nothing for a consumer sale' do
    result = described_class.call(order: order)

    expect(result).to be_success
    expect(result.value).to eq([])
  end

  context 'for a business customer' do
    let(:store) { @default_store }
    let(:company) { create(:company, store: store) }
    # The purchase points at a division; certificates resolve through its
    # legal entity — the parent company node.
    let(:division) { create(:company, store: store, kind: 'division', parent: company) }
    let(:germany) { create(:country, iso: 'DE', name: 'Germany') }
    let(:berlin) { create(:state, country: germany, abbr: 'BE', name: 'Berlin') }

    before do
      order.update!(company: division,
                    ship_address: create(:address, country: germany, state: berlin),
                    bill_address: create(:address, country: germany, state: berlin))
    end

    it 'turns an active certificate into a claim' do
      create(:tax_exemption_certificate, :verified, company: company,
                                                    reason_code: 'resale', certificate_number: 'DE-RESALE-1',
                                                    country_code: germany&.iso, state_code: berlin&.abbr)

      exemption = described_class.call(order: order.reload).value.sole

      expect(exemption.reason_code).to eq('RESALE')
      expect(exemption.reason_name).to eq('Resale')
      expect(exemption.certificate_number).to eq('DE-RESALE-1')
      expect(exemption.country_code).to eq('DE')
      expect(exemption.state_code).to eq('BE')
    end

    it 'returns one entry per certificate' do
      create(:tax_exemption_certificate, :verified, company: company, reason_code: 'resale')
      create(:tax_exemption_certificate, :verified, company: company, reason_code: 'government')

      expect(described_class.call(order: order.reload).value.map(&:reason_code)).
        to contain_exactly('RESALE', 'GOVERNMENT')
    end

    # Recorded before reasons existed and not yet linked by the upgrade step.
    it 'claims with the old code of a certificate not linked to a reason' do
      certificate = create(:tax_exemption_certificate, :verified, company: company)
      certificate.update_columns(tax_exemption_reason_id: nil, reason_code: 'G')

      expect(described_class.call(order: order.reload).value.sole).to have_attributes(reason_code: 'G', reason_name: nil)
    end

    it 'skips a certificate whose reason is gone, rather than failing' do
      certificate = create(:tax_exemption_certificate, :verified, company: company)
      certificate.update_columns(tax_exemption_reason_id: certificate.tax_exemption_reason_id.to_i + 1_000, reason_code: nil)

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    it 'ignores a certificate awaiting verification' do
      create(:tax_exemption_certificate, company: company)

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    it 'ignores one whose date has passed' do
      create(:tax_exemption_certificate, :expired, company: company)

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    # The sale is taxed at the counter, so that is the jurisdiction a certificate must cover.
    it "claims with the counter's certificate when the customer collects the order" do
      bavaria = create(:state, country: germany, abbr: 'BY', name: 'Bavaria')
      counter = create(:stock_location, pickup_enabled: true, address1: 'Marienplatz 1', city: 'Munich',
                                        country_code: 'DE', state_code: bavaria.abbr, zipcode: '80331')
      fulfillment = order.fulfillments.first
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(create(:pickup_delivery_method), true)
      order.update_columns(preferred_stock_location_id: counter.id)
      create(:tax_exemption_certificate, :verified, company: company, certificate_number: 'DE-BY-1',
                                                    country_code: 'DE', state_code: 'BY')
      create(:tax_exemption_certificate, :verified, company: company, certificate_number: 'DE-BE-1',
                                                    country_code: 'DE', state_code: 'BE')

      expect(described_class.call(order: order.reload).value.map(&:certificate_number)).to eq(['DE-BY-1'])
    end

    it 'ignores one held for another jurisdiction' do
      create(:tax_exemption_certificate, :verified, company: company, country_code: create(:country, iso: 'FR')&.iso)

      expect(described_class.call(order: order.reload).value).to eq([])
    end

    # Tax needs a destination before an exemption can be scoped to one.
    it 'resolves nothing before the buyer gives an address' do
      order.update!(ship_address: nil, bill_address: nil)
      create(:tax_exemption_certificate, :verified, company: company)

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
