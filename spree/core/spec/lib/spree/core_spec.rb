require 'spec_helper'

describe Spree do
  describe '.customer_class' do
    after do
      described_class.customer_class = 'Spree::Customer'
    end

    context 'when customer_class is a Class instance' do
      it 'raises an error' do
        described_class.customer_class = Spree::Customer

        expect { described_class.customer_class }.to raise_error(RuntimeError)
      end
    end

    context 'when customer_class is a Symbol instance' do
      it 'returns the customer_class constant' do
        described_class.customer_class = :'Spree::Customer'

        expect(described_class.customer_class).to eq(Spree::Customer)
      end
    end

    context 'when customer_class is a String instance' do
      it 'returns the customer_class constant' do
        described_class.customer_class = 'Spree::Customer'

        expect(described_class.customer_class).to eq(Spree::Customer)
      end
    end

    context 'when constantize is false' do
      it 'returns the customer_class as a String' do
        described_class.customer_class = 'Spree::Customer'

        expect(described_class.customer_class(constantize: false)).to eq('Spree::Customer')
      end
    end
  end

  describe '.user_class (deprecated alias for .customer_class)' do
    after do
      described_class.customer_class = 'Spree::Customer'
    end

    it 'delegates reads and writes to customer_class' do
      expect(Spree::Deprecation).to receive(:warn).with(/Spree.user_class= is deprecated/)
      expect(Spree::Deprecation).to receive(:warn).with(/Spree.user_class is deprecated/)

      described_class.user_class = 'Spree::Customer'

      expect(described_class.user_class).to eq(Spree::Customer)
      expect(described_class.customer_class).to eq(Spree::Customer)
    end
  end

  describe '.admin_user_class' do
    after do
      described_class.admin_user_class = 'Spree::AdminUser'
    end

    context 'when admin_user_class is a Class instance' do
      it 'raises an error' do
        described_class.admin_user_class = Spree::AdminUser

        expect { described_class.admin_user_class }.to raise_error(RuntimeError)
      end
    end

    context 'when admin_user_class is a Symbol instance' do
      it 'returns the admin_user_class constant' do
        described_class.admin_user_class = :'Spree::AdminUser'

        expect(described_class.admin_user_class).to eq(Spree::AdminUser)
      end
    end

    context 'when admin_user_class is a String instance' do
      it 'returns the admin_user_class constant' do
        described_class.admin_user_class = 'Spree::AdminUser'

        expect(described_class.admin_user_class).to eq(Spree::AdminUser)
      end
    end

    context 'when constantize is false' do
      it 'returns the admin_user_class as a String' do
        described_class.admin_user_class = 'Spree::AdminUser'

        expect(described_class.admin_user_class(constantize: false)).to eq('Spree::AdminUser')
      end
    end
  end

  describe '.private_storage_service_name' do
    after do
      described_class.private_storage_service_name = nil
    end

    context 'when private_storage_service_name is a Symbol instance' do
      it 'returns the private_storage_service_name as a symbol' do
        described_class.private_storage_service_name = :my_secret_asset_store

        expect(described_class.private_storage_service_name).to eq(:my_secret_asset_store)
      end
    end

    context 'when private_storage_service_name is a String instance' do
      it 'returns the private_storage_service_name as a symbol' do
        described_class.private_storage_service_name = 'my_hidden_asset_store'

        expect(described_class.private_storage_service_name).to eq(:my_hidden_asset_store)
      end
    end

    context 'when private_storage_service_name is set to nil' do
      it 'returns the private_storage_service_name as the default service' do
        described_class.private_storage_service_name = nil

        expect(described_class.private_storage_service_name).to eq(Rails.application.config.active_storage.service)
      end
    end
  end

  describe '.install_id' do
    it "returns the default store's identifier" do
      allow(Spree::Store).to receive(:default).and_return(Spree::Store.new(
                                                            name: 'Other Store 1',
                                                            code: 'other-1',
                                                            url: 'other1.example.com',
                                                            mail_from_address: 'no-reply@example.com',
                                                            default_currency: 'USD',
                                                            supported_currencies: 'USD,EUR,GBP',
                                                            preferred_install_id: 'stored-id'
                                                          ))

      expect(described_class.install_id).to eq('stored-id')
    end

    it 'returns nil without a default store' do
      allow(Spree::Store).to receive(:default).and_return(nil)

      expect(described_class.install_id).to be_nil
    end
  end

  describe '.refresh_provider_registries!' do
    let(:real) { Spree::DeliveryRateProvider::Internal }

    # After a code reload the registry still holds the unloaded class object:
    # a different object answering to the real class's name.
    let(:stale) do
      Class.new(Spree::DeliveryRateProvider::Base).tap do |klass|
        klass.define_singleton_method(:name) { 'Spree::DeliveryRateProvider::Internal' }
      end
    end
    let(:anonymous) { Class.new(Spree::DeliveryRateProvider::Base) }

    around do |example|
      original = Spree.delivery_rate_providers.dup
      example.run
    ensure
      Spree.delivery_rate_providers.replace(original)
    end

    # In place, because gems append with `Spree.delivery_rate_providers <<`
    # and must keep their entry across the refresh.
    it 'swaps a stale entry for the class currently answering to its name, in place' do
      registry = Spree.delivery_rate_providers
      registry.map! { |entry| entry == real ? stale : entry }
      registry << anonymous

      Spree.refresh_provider_registries!

      expect(Spree.delivery_rate_providers).to equal(registry)
      expect(registry).to include(real)
      expect(registry).not_to include(stale)
      expect(registry).to include(anonymous)
    end

    it 'refreshes cart copiers, which are called on every checkout' do
      stale_copier = Class.new.tap { |klass| klass.define_singleton_method(:name) { 'Spree::Orders::CreateFromCart' } }
      original = Spree.cart_copiers.dup
      Spree.cart_copiers << stale_copier

      Spree.refresh_provider_registries!

      expect(Spree.cart_copiers).to include(Spree::Orders::CreateFromCart)
      expect(Spree.cart_copiers).not_to include(stale_copier)
    ensure
      Spree.cart_copiers.replace(original)
    end
  end
end
