require 'spec_helper'

RSpec.shared_examples 'a taxation host' do
  let(:store) { @default_store }
  let(:bill_address) { spree_addresses(:home) }
  let(:ship_address) { spree_addresses(:office) }

  describe '#tax_address' do
    it 'uses the ship address when the store prefers it' do
      stub_store_preferences(store, tax_using_ship_address: true)
      expect(record.tax_address).to eq(ship_address)
    end

    it 'uses the bill address when the store prefers it' do
      stub_store_preferences(store, tax_using_ship_address: false)
      expect(record.tax_address).to eq(bill_address)
    end
  end

  describe '#tax_total' do
    it 'sums included and additional tax' do
      record.included_tax_total = 5
      record.additional_tax_total = 3

      expect(record.tax_total).to eq(8)
    end
  end

  describe '#resolved_tax_identifier' do
    let(:customer) { spree_customers(:jane) }

    before { record.update!(customer: customer) }

    it 'treats a buyer with no registration as a consumer' do
      expect(record.resolved_tax_identifier).to be_nil
    end

    it 'falls back to the customer registration' do
      identifier = Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: customer)

      expect(record.resolved_tax_identifier).to eq(identifier)
    end

    it 'prefers a verified registration over a newer unverified one' do
      verified = Spree::TaxIdentifier.create!(
        kind: 'eu_vat',
        value: 'DE100000016',
        owner: customer,
        validation_status: 'verified',
        validated_at: Time.current,
        validation_evidence: { 'registry' => 'vies', 'name' => 'Musterfirma GmbH' }
      )
      Spree::TaxIdentifier.create!(value: 'DE100000024', owner: customer, kind: 'gb_vat')

      expect(record.resolved_tax_identifier).to eq(verified)
    end

    context 'when the sale is for a business' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      # The purchase points at a division; the registration resolves through
      # its legal entity — the parent company node.
      let(:division) { Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company) }

      before do
        Spree::CompanyMembership.create!(company: division, customer: customer)
        record.update!(company: division)
      end

      # The invoice is addressed to the entity, so its registration wins.
      it 'prefers the company registration over the buyer own' do
        Spree::TaxIdentifier.create!(value: 'DE100000032', owner: customer, kind: 'eu_vat')
        company_identifier = Spree::TaxIdentifier.create!(value: 'DE100000049', owner: company, kind: 'eu_vat')

        expect(record.resolved_tax_identifier).to eq(company_identifier)
      end

      it 'still falls back to the buyer when the company has none' do
        identifier = Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000057', owner: customer)

        expect(record.resolved_tax_identifier).to eq(identifier)
      end

      it 'prefers a verified company registration' do
        verified = Spree::TaxIdentifier.create!(
          kind: 'eu_vat',
          value: 'DE100000016',
          owner: company,
          validation_status: 'verified',
          validated_at: Time.current,
          validation_evidence: { 'registry' => 'vies', 'name' => 'Musterfirma GmbH' }
        )
        Spree::TaxIdentifier.create!(value: 'DE100000065', owner: company, kind: 'gb_vat')

        expect(record.resolved_tax_identifier).to eq(verified)
      end
    end

    it 'prefers the record own override over the customer registration' do
      Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000073', owner: customer)
      override = Spree::TaxIdentifier.create!(value: 'DE100000081', kind: 'eu_vat', owner: record)

      expect(record.resolved_tax_identifier).to eq(override)
    end
  end

  describe '#tax_estimate_inputs' do
    let(:customer) { spree_customers(:jane) }

    before { record.update!(customer: customer) }

    it 'carries the effective date, the buyer registration and the exemptions' do
      identifier = Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000090', owner: customer)
      exemption = Spree::TaxExemption.new(reason_code: 'resale')
      allow(Spree.tax_resolve_exemptions_service).to receive(:new).
        and_return(instance_double(Spree::Tax::ResolveExemptions,
                                   call: Spree::ServiceModule::Result.new(true, [exemption], nil)))

      inputs = record.tax_estimate_inputs

      expect(inputs[:tax_date]).to be_present
      expect(inputs[:tax_identifier]).to eq(identifier)
      expect(inputs[:exemptions]).to eq([exemption])
    end

    # The resolver is swappable, so a host's handler can hand core an entry the
    # provider would read as "the whole order is exempt". Charging tax is the
    # safe direction, so it is dropped and reported rather than passed on.
    it 'drops an exemption whose overrides cannot name their line' do
      unusable = Spree::TaxExemption.new(
        reason_code: 'resale',
        item_overrides: [Spree::TaxExemption::ItemOverride.new(exempt: false)]
      )
      allow(Spree.tax_resolve_exemptions_service).to receive(:new).
        and_return(instance_double(Spree::Tax::ResolveExemptions,
                                   call: Spree::ServiceModule::Result.new(true, [unusable], nil)))
      allow(Rails.error).to receive(:report)

      expect(record.tax_estimate_inputs[:exemptions]).to be_empty
      expect(Rails.error).to have_received(:report).
        with(instance_of(Spree::Tax::UnusableExemptionError), hash_including(handled: true))
    end

    it 'keeps a usable one alongside it' do
      usable = Spree::TaxExemption.new(reason_code: 'resale')
      unusable = Spree::TaxExemption.new(
        reason_code: 'government',
        item_overrides: [Spree::TaxExemption::ItemOverride.new(exempt: false)]
      )
      allow(Spree.tax_resolve_exemptions_service).to receive(:new).
        and_return(instance_double(Spree::Tax::ResolveExemptions,
                                   call: Spree::ServiceModule::Result.new(true, [usable, unusable], nil)))
      allow(Rails.error).to receive(:report)

      expect(record.tax_estimate_inputs[:exemptions]).to eq([usable])
    end

    it 'is accepted whole by the provider contract' do
      expect { Spree::TaxProvider::Internal.new.estimate(record, [], **record.tax_estimate_inputs) }.
        not_to raise_error
    end
  end

  # Both hosts own lines and fees through the exactly-one owner FK, so a row
  # needs the matching key.
  def owner_attributes
    record.is_a?(Spree::Cart) ? { cart: record } : { order: record }
  end

  describe '#pre_tax_item_amount / #pre_tax_total' do
    it 'sums line item and fulfillment pre-tax amounts' do
      Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, **owner_attributes).
        update_column(:pre_tax_amount, 7)

      expect(record.pre_tax_item_amount).to eq(7)
      expect(record.pre_tax_total).to eq(7)
    end
  end

  describe '#taxable_items' do
    it 'withholds customs duties while keeping every other fee' do
      Spree::Fee.create!(amount: 20, kind: 'duty', label: 'Import duty', **owner_attributes)
      surcharge = Spree::Fee.create!(amount: 5, kind: 'surcharge', label: 'Handling', **owner_attributes)

      expect(record.taxable_items.grep(Spree::Fee)).to contain_exactly(surcharge)
    end

    # The associations load empty at record creation, and recalculation asks
    # for taxable items right after adjusters have written fees — so this must
    # read fresh, not from the cache, on both hosts.
    it 'sees fees written after the association was first loaded' do
      record.fees.load

      late = Spree::Fee.create!(amount: 5, kind: 'handling', label: 'Late fee', **owner_attributes)

      expect(record.taxable_items).to include(late)
    end
  end
end

RSpec.describe Spree::Purchase::Taxation do
  use_record_fixtures

  context 'included in Spree::Cart' do
    let(:record) { spree_carts(:empty).tap { |cart| cart.update!(ship_address: ship_address, bill_address: bill_address) } }

    it_behaves_like 'a taxation host'
  end

  context 'included in Spree::Order' do
    let(:record) { spree_orders(:empty).tap { |order| order.update!(ship_address: ship_address, bill_address: bill_address) } }

    it_behaves_like 'a taxation host'

    describe '#resolved_tax_identifier on a placed order' do
      let(:customer) { spree_customers(:jane) }
      let(:record) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }

      it 'reads its own snapshot and never re-resolves' do
        Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000104', owner: customer)

        expect(record.resolved_tax_identifier).to be_nil

        snapshot = Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: record, source: 'customer')
        expect(record.reload.resolved_tax_identifier).to eq(snapshot)
      end
    end

    # A certificate lapses on its own date with nothing written to it, so a
    # credit filed months later must read what the sale was priced with rather
    # than what resolves on the day.
    describe '#usable_exemptions on a placed order' do
      let(:record) { spree_orders(:placed) }

      # A resolver answering something the snapshot never contains, so which
      # source was read is visible in the result rather than in a call count —
      # completing an order resolves exemptions of its own accord.
      before do
        live = Spree::TaxExemption.new(reason_code: 'resolved_live')
        allow(Spree).to receive(:tax_resolve_exemptions_service).and_return(
          class_double(Spree::Tax::ResolveExemptions,
                       new: instance_double(Spree::Tax::ResolveExemptions, call: double(value: [live])))
        )
      end

      it 'answers from its frozen claims instead of resolving again' do
        record.update_column(:applied_tax_exemptions,
                             [{ 'reason_code' => 'resale', 'certificate_number' => 'CERT-1',
                                'country_code' => 'US', 'state_code' => 'CA', 'item_overrides' => [] }])

        claim = record.reload.usable_exemptions.sole

        expect(claim).to be_a(Spree::TaxExemption)
        expect(claim.reason_code).to eq('resale')
        expect(claim.certificate_number).to eq('CERT-1')
        expect(claim.covers_jurisdiction?('US', 'CA')).to be(true)
        expect(claim.covers_jurisdiction?('US', 'NY')).to be(false)
      end

      it 'rebuilds the per-line carve-outs a claim was narrowed by' do
        line_item = record.line_items.first
        record.update_column(:applied_tax_exemptions,
                             [{ 'reason_code' => 'resale', 'item_overrides' => [
                               { 'item_id' => line_item.prefixed_id, 'exempt' => false, 'reason_code' => nil }
                             ] }])

        claim = record.reload.usable_exemptions.sole

        expect(claim.covers_item?(line_item)).to be(false)
      end

      # An empty snapshot records "found no claim", not an absence. Read as
      # absent, a certificate added later would explain a sale it never touched.
      it 'keeps answering nothing when it froze nothing' do
        record.update_column(:applied_tax_exemptions, [])

        expect(record.reload.usable_exemptions).to eq([])
      end

      # Only nil is the legacy state — orders placed before the column existed.
      it 'resolves live only when it holds no snapshot at all' do
        expect(record.applied_tax_exemptions).to be_nil
        expect(record.usable_exemptions.map(&:reason_code)).to eq(['resolved_live'])
      end
    end
  end

  describe '#tax_address_for' do
    let(:order) { spree_orders(:draft) }
    let(:line_item) { order.line_items.first }
    let(:fulfillment) { order.fulfillments.first }
    let(:counter) do
      Spree::StockLocation.create!(
        name: 'Location 1',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        pickup_enabled: true,
        address1: '400 Broad St',
        city: 'Seattle',
        state_code: 'WA',
        zipcode: '98109',
        country_code: 'US'
      )
    end

    def collect_at_counter
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(Spree::DeliveryMethod.create!(
                                        name: 'Store pickup 1',
                                        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
                                        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
                                      ), true)
      order.update_columns(preferred_stock_location_id: counter.id)
      order.reload
    end

    it "is the order's tax address for a delivered item" do
      expect(order.tax_address_for(line_item)).to eq(order.tax_address)
    end

    # The customer takes the goods at the counter, so its jurisdiction taxes them.
    it "is the counter's address for an item the customer collects" do
      collect_at_counter

      expect(order.tax_address_for(order.line_items.first)).to have_attributes(city: 'Seattle', state_code: 'WA')
      expect(order.tax_address_for(order.fulfillments.first)).to have_attributes(city: 'Seattle', state_code: 'WA')
    end

    it "leaves the order's own tax address alone, which pricing reads" do
      collect_at_counter

      expect(order.tax_address.state_code).to eq('NY')
      expect(order.tax_country.iso).to eq('US')
    end

    context 'with an order-level charge' do
      let!(:fee) { Spree::Fee.create!(order: order, amount: 5, kind: 'surcharge', label: 'Handling') }

      it "follows the order's tax address" do
        collect_at_counter

        expect(order.tax_address_for(fee)).to eq(order.tax_address)
      end

      it 'is the counter when the order has no address and is collected from one' do
        collect_at_counter
        order.update_columns(ship_address_id: nil, bill_address_id: nil)

        expect(order.reload.tax_address_for(fee)).to have_attributes(city: 'Seattle', state_code: 'WA')
      end
    end

    it 'lists every place tax is due once' do
      collect_at_counter

      expect(order.tax_addresses.map(&:state_code)).to eq(['WA'])
    end

    it "reads a line's counter past an item left naming a fulfillment that is gone" do
      collect_at_counter
      line_item = order.line_items.first
      line_item.fulfillment_items.first.dup.tap { |item| item.fulfillment_id = 0 }.save!(validate: false)

      expect(order.tax_destinations([line_item])[line_item]).to have_attributes(city: 'Seattle', state_code: 'WA')
    end

    it 'keeps two suites on one street apart' do
      fee = Spree::Fee.create!(order: order, amount: 5, kind: 'surcharge', label: 'Handling')
      collect_at_counter
      counter.update_columns(address2: 'Suite A')
      [order.ship_address, order.bill_address].each do |address|
        address.update_columns(address1: '400 Broad St', address2: 'Suite B', city: 'Seattle', state_code: 'WA',
                               postal_code: '98109', country_code: 'US')
      end
      order.reload

      expect(order.tax_addresses([order.line_items.first, fee]).map(&:address2)).to contain_exactly('Suite A', 'Suite B')
    end
  end
end
