require 'spec_helper'

describe Spree::TaxProvider::Base, type: :model do
  subject(:provider) { described_class.new }

  let(:order) { create(:order_with_line_items, line_items_count: 1) }

  describe '#estimate' do
    it 'is the one method a provider must implement' do
      expect { provider.estimate(order) }.to raise_error(NotImplementedError, /estimate/)
    end

    it 'accepts the full typed input set' do
      expect do
        provider.estimate(order, order.line_items.to_a, tax_date: Time.current,
                                                        tax_identifier: nil, exemptions: [], context: { 'key' => 'value' })
      end.to raise_error(NotImplementedError)
    end
  end

  describe 'lifecycle methods' do
    it 'no-ops for a provider without a remote ledger' do
      expect(provider.commit(order)).to be_nil
      expect(provider.void(order)).to be_nil
      expect(provider.commit_replacement(order, [])).to be_nil
      expect(provider.refund(order, [], amount: 10, tax_date: order.completed_at)).to be_nil
    end

    # The items are what identifies the credit — a bare amount could not say
    # which lines, at which rates, in which jurisdiction. The amount rides
    # alongside because it can be less than those lines are worth, and a
    # provider must not credit tax the merchant never repaid.
    it 'takes the refunded items, and how much actually went back' do
      expect(provider.method(:refund).parameters).to eq(
        [[:req, :order], [:req, :return_items], [:key, :amount], [:key, :tax_date]]
      )
    end
  end

  describe '#estimate_refund' do
    it 'is for each provider to implement' do
      expect { provider.estimate_refund(order, []) }.to raise_error(NotImplementedError, /estimate_refund/)
    end
  end

  describe '#estimate_replacement' do
    it 'is for each provider to implement' do
      expect { provider.estimate_replacement(order, []) }.to raise_error(NotImplementedError, /estimate_replacement/)
    end
  end

  describe 'capability declarations' do
    it 'claims everything is supported until a provider says otherwise' do
      expect(described_class.unsupported_capabilities).to eq([])
      expect(described_class.available_for_store?(order.store)).to be(true)
    end
  end

  describe 'self-description for the admin' do
    it 'presents id, name, availability and limits' do
      hash = Spree::TaxProvider::Internal.to_api_hash(order.store)

      expect(hash[:id]).to eq('internal')
      expect(hash[:name]).to eq('Spree tax rates')
      expect(hash[:available]).to be(true)
      expect(hash[:default]).to be(true)
      expect(hash[:exemption_reason_codes]).to be_nil
      expect(hash[:tax_code_lookup]).to be(false)
      expect(hash[:unsupported_capabilities].map { |capability| capability[:key] }).to eq(
        %w[us_local_tax reverse_charge oss_thresholds proportional_delivery_tax]
      )
    end

    it 'says what each limit costs the merchant, not just its name' do
      local_tax = Spree::TaxProvider::Internal.unsupported_capability_details.
                  find { |capability| capability[:key] == 'us_local_tax' }

      expect(local_tax[:label]).to eq('US local tax')
      expect(local_tax[:description]).to include('County, city and district')
    end

    it 'falls back to a humanized key for a capability with no strings' do
      stub_const('SpecOddProvider', Class.new(described_class) do
        def self.unsupported_capabilities
          [:margin_scheme_goods]
        end
      end)

      capability = SpecOddProvider.unsupported_capability_details.sole

      expect(capability[:label]).to eq('Margin scheme goods')
      expect(capability).not_to have_key(:description)
    end

    it 'lets a provider gem name itself rather than wear a mangled class name' do
      stub_const('SpreeTaxAvalara::TaxProvider', Class.new(described_class) do
        def self.display_name
          'Avalara AvaTax'
        end
      end)

      expect(SpreeTaxAvalara::TaxProvider.to_api_hash(order.store)[:name]).to eq('Avalara AvaTax')
      expect(SpreeTaxAvalara::TaxProvider.to_api_hash(order.store)[:default]).to be(false)
    end

    it 'offers the exemption reason codes an engine reads' do
      stub_const('SpecCodedProvider', Class.new(described_class) do
        def self.exemption_reason_codes
          { 'G' => 'RESALE' }
        end
      end)

      expect(SpecCodedProvider.to_api_hash(order.store)[:exemption_reason_codes]).to eq([{ value: 'G', label: 'RESALE' }])
    end

    it 'finds a registered engine by its shorthand, and nothing by a class name' do
      expect(described_class.registered('internal')).to eq(Spree::TaxProvider::Internal)
      expect(described_class.registered('Spree::TaxProvider::Internal')).to be_nil
      expect(described_class.registered('no_such_engine')).to be_nil
    end

    it 'searches no tax codes unless an engine has a catalogue of them' do
      expect(described_class.tax_codes(order.store, query: 'clothing')).to be_nil
      expect(described_class.tax_code_lookup?).to be(false)
    end

    it 'reports no setup issues unless an engine finds some' do
      expect(described_class.setup_issues(order.store)).to eq([])
      expect(Spree::TaxProvider::Internal.to_api_hash(order.store)[:setup_issues]).to eq([])
    end

    it "carries an engine's setup issues for the store" do
      stub_const('SpecFussyProvider', Class.new(described_class) do
        def self.setup_issues(store)
          [{ key: 'origin_incomplete', label: "#{store.name} has a location without an address" }]
        end
      end)

      expect(SpecFussyProvider.to_api_hash(order.store)[:setup_issues]).to eq(
        [{ key: 'origin_incomplete', label: "#{order.store.name} has a location without an address" }]
      )
    end

    it 'says so when an engine offers a tax code search' do
      stub_const('SpecSearchableProvider', Class.new(described_class) do
        def self.tax_codes(_store, query:)
          [{ code: 'PC040100', description: "Clothing matching #{query}" }]
        end
      end)

      expect(SpecSearchableProvider.tax_code_lookup?).to be(true)
      expect(SpecSearchableProvider.to_api_hash(order.store)[:tax_code_lookup]).to be(true)
    end
  end

  describe 'Spree.default_tax_provider' do
    it 'is the internal provider out of the box' do
      expect(Spree.default_tax_provider).to eq(Spree::TaxProvider::Internal)
    end

    it 'accepts a class name, for an initializer naming a provider before autoload' do
      original = Rails.application.config.spree.default_tax_provider
      Spree.default_tax_provider = 'Spree::TaxProvider::Internal'

      expect(Spree.default_tax_provider).to eq(Spree::TaxProvider::Internal)
      expect(Spree.default_tax_provider.new).to be_a(Spree::TaxProvider::Internal)
    ensure
      Spree.default_tax_provider = original
    end
  end

  it 'no longer answers a standalone exemption question' do
    expect(provider).not_to respond_to(:exempt?)
  end
end
