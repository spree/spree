require 'spec_helper'

RSpec.describe SpreeAvalara do
  use_record_fixtures

  it 'names itself consistently for tax rows and for Avalara' do
    expect(described_class::PROVIDER_ID).to eq('avalara')
    expect(described_class::APP_NAME).to be_present
    expect(described_class::APP_VERSION).to be_present
  end

  it 'loads as a Rails engine with its translations' do
    expect(described_class::Engine.root.join('config', 'locales', 'en.yml')).to exist
    expect(I18n.t('spree.integrations.avalara.description')).to include('Avalara AvaTax')
  end

  describe '.company_code' do
    let(:store) { spree_stores(:other) }
    let(:integration) do
      SpreeAvalara::Integration.new(
        store: store,
        preferred_account_number: '2000000000',
        preferred_license_key: 'test_license_key',
        preferred_company_code: 'DEFAULT'
      )
    end
    let!(:default_entity) do
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 1 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      )
    end
    let(:eu_entity) do
      Spree::BusinessEntity.create!(
        name: 'Acme Trading 2 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '2 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: store
      ).tap { |entity| entity.set_external_id('avalara', 'EU-GMBH') }
    end
    let(:eu_market) do
      Spree::Market.create!(
        countries: [Spree::Country.by_iso('FR')],
        name: 'Europe',
        currency: 'EUR',
        default_locale: 'de',
        tax_inclusive: true,
        store: store,
        business_entity: eu_entity
      )
    end
    let(:cart) { Spree::Cart.create!(store: store, market: eu_market, currency: 'EUR') }
    let(:order) { Spree::Order.create!(email: 'buyer@example.com', store: store, market: eu_market, currency: 'EUR') }

    it "is the code of the market's business entity" do
      expect(described_class.company_code(cart, integration)).to eq('EU-GMBH')
      expect(described_class.company_code(order, integration)).to eq('EU-GMBH')
    end

    it "is the default entity's code for a market that names no entity" do
      default_entity.set_external_id('avalara', 'US-INC')
      eu_market.update!(business_entity: nil)

      expect(described_class.company_code(cart, integration)).to eq('US-INC')
    end

    # A store with one company sets the code on the integration and nowhere else.
    it "falls back to the integration's code when the entity records none" do
      eu_entity.set_external_id('avalara', nil)

      expect(described_class.company_code(cart, integration)).to eq('DEFAULT')
    end

    it "is the integration's code for a store with no business entity" do
      bare = Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )

      expect(described_class.company_code(Spree::Cart.create!(currency: 'USD', store: bare), integration)).to eq('DEFAULT')
    end

    describe 'a seller sale' do
      let(:seller) { Spree::Seller.create!(name: 'Seller 1', store: store) }

      # No business entity makes this sale: the seller is its issuer.
      it "is the integration's code when the seller remits their own tax" do
        order.update_column(:seller_id, seller.id)
        Spree::LineItem.create!(
          variant: spree_variants(:shirt),
          quantity: 1,
          price: 10,
          cart: cart,
          order: nil
        ).update_column(:seller_id, seller.id)

        expect(described_class.company_code(order, integration)).to eq('DEFAULT')
        expect(described_class.company_code(cart.reload, integration)).to eq('DEFAULT')
      end

      it "is the business entity's code when the marketplace remits the seller's tax" do
        seller.update!(tax_remittance: 'platform')
        order.update_column(:seller_id, seller.id)

        expect(described_class.company_code(order, integration)).to eq('EU-GMBH')
      end

      # One quote names one company, and part of this cart is the entity's own sale.
      it "is the business entity's code for a cart that mixes the seller's lines with the store's own" do
        Spree::LineItem.create!(
          variant: spree_variants(:shirt),
          quantity: 1,
          price: 10,
          cart: cart,
          order: nil
        ).update_column(:seller_id, seller.id)
        Spree::LineItem.create!(variant: spree_variants(:cap), quantity: 1, price: 10, cart: cart, order: nil)

        expect(described_class.company_code(cart.reload, integration)).to eq('EU-GMBH')
      end
    end

    describe 'a placed order' do
      before { order.update_column(:completed_at, Time.current) }

      # Recorded by commit before the sale is filed.
      it 'stays with the company its sale was filed under' do
        order.update_column(:metadata, { 'avalara_company_code' => 'EU-OLD' })

        expect(described_class.company_code(order, integration)).to eq('EU-OLD')
      end

      # Placed before orders recorded their company, when every sale went to
      # the integration's. The legacy extension left nothing on its orders.
      it "is the integration's code when the order records none" do
        expect(described_class.selling_company_code(order, integration)).to eq('EU-GMBH')
        expect(described_class.company_code(order, integration)).to eq('DEFAULT')
      end
    end
  end

  describe 'timeouts' do
    around do |example|
      original = ENV.to_hash
      # An exported override would otherwise fail the default-value examples.
      ENV.delete('SPREE_AVALARA_OPEN_TIMEOUT')
      ENV.delete('SPREE_AVALARA_READ_TIMEOUT')
      example.run
      ENV.replace(original)
    end

    it 'defaults to values a checkout can wait for' do
      expect(described_class.open_timeout).to eq(2.0)
      expect(described_class.read_timeout).to eq(6.0)
    end

    it 'takes deployment overrides from the environment' do
      ENV['SPREE_AVALARA_OPEN_TIMEOUT'] = '0.25'
      ENV['SPREE_AVALARA_READ_TIMEOUT'] = '1.5'

      expect(described_class.open_timeout).to eq(0.25)
      expect(described_class.read_timeout).to eq(1.5)
    end
  end

  describe 'errors' do
    it 'carries the AvaTax status and details on a request failure' do
      error = described_class::RequestError.new('boom', status: 401, details: { 'code' => 'AuthenticationIncomplete' })

      # This gem's own class, not core's: whether a failure means "could not
      # ask" or "was told no" depends on the status, and TaxProvider decides
      # that at the contract boundary.
      expect(error).to be_a(described_class::Error)
      expect(error).not_to be_a(Spree::Tax::ProviderError)
      expect(error.message).to eq('boom')
      expect(error.status).to eq(401)
      expect(error.details).to eq('code' => 'AuthenticationIncomplete')
    end

    it 'treats a missing integration as one of its own errors' do
      expect(described_class::NotConfiguredError.new).to be_a(described_class::Error)
    end
  end
end
