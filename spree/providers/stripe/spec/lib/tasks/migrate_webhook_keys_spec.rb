require 'spec_helper'
require 'rake'

Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
load SpreeStripe::Engine.root.join('lib', 'tasks', 'migrate_webhook_keys.rake')

describe SpreeStripe::WebhookKeysMigrator do
  let(:connection) { ActiveRecord::Base.connection }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') }
    )
  end

  # The legacy tables are gone from 6.0 schemas, so they are built in the
  # shape a 5.x install left behind — once, outside the example's transaction,
  # because MySQL commits any open transaction when a table is created.
  before(:all) do
    connection = ActiveRecord::Base.connection
    connection.create_table(described_class::LEGACY_KEYS_TABLE, force: true) do |t|
      t.string :stripe_id
      t.string :signing_secret
      t.timestamps
    end
    connection.create_table(described_class::LEGACY_JOIN_TABLE, force: true) do |t|
      t.bigint :payment_method_id
      t.bigint :webhook_key_id
      t.timestamps
    end
  end

  after(:all) do
    ActiveRecord::Base.connection.drop_table described_class::LEGACY_KEYS_TABLE, if_exists: true
    ActiveRecord::Base.connection.drop_table described_class::LEGACY_JOIN_TABLE, if_exists: true
  end

  before do
    key = described_class.new.send(:key_model).create!(stripe_id: 'we_legacy', signing_secret: 'whsec_legacy')
    connection.insert(
      "INSERT INTO #{described_class::LEGACY_JOIN_TABLE} (payment_method_id, webhook_key_id, created_at, updated_at) " \
      "VALUES (#{gateway.id}, #{key.id}, #{connection.quote(Time.current)}, #{connection.quote(Time.current)})"
    )
  end

  it 'moves the signing secret into the encrypted column, never into preferences' do
    expect(described_class.new.call).to include(migrated: 1)

    reloaded = SpreeStripe::Gateway.find(gateway.id)
    expect(reloaded.preferred_webhook_signing_secret).to eq('whsec_legacy')
    expect(reloaded.preferred_webhook_endpoint_id).to eq('we_legacy')
    expect(reloaded.preferences).not_to have_key('webhook_signing_secret')

    raw = connection.select_value("SELECT secret_preferences FROM spree_payment_methods WHERE id = #{gateway.id}")
    expect(raw).not_to include('whsec_legacy')
  end

  context 'when the key was stored before encryption keys were configured' do
    # 5.x encrypted these columns only when keys were set, so a store that
    # added them for 6.0 still holds this row in plaintext.
    before do
      connection.update("UPDATE #{described_class::LEGACY_KEYS_TABLE} SET stripe_id = 'we_plain', signing_secret = 'whsec_plain'")
    end

    it 'reads the plaintext key and moves it' do
      expect(described_class.new.call).to include(migrated: 1)

      reloaded = SpreeStripe::Gateway.find(gateway.id)
      expect(reloaded.preferred_webhook_signing_secret).to eq('whsec_plain')
      expect(reloaded.preferred_webhook_endpoint_id).to eq('we_plain')
    end
  end

  context 'when the key was encrypted with keys this install does not have' do
    before do
      foreign = ActiveRecord::Encryption::Encryptor.new.encrypt(
        'whsec_foreign', key_provider: ActiveRecord::Encryption::DerivedSecretKeyProvider.new('another install')
      )
      connection.update("UPDATE #{described_class::LEGACY_KEYS_TABLE} SET signing_secret = #{connection.quote(foreign)}")
    end

    def expect_gateway_failed(result)
      expect(result).to include(migrated: 0)
      expect(result[:failed]).to contain_exactly(hash_including(gateway_id: gateway.id))
      expect(SpreeStripe::Gateway.find(gateway.id).preferred_webhook_signing_secret).to be_blank
    end

    it 'fails the gateway instead of copying the ciphertext' do
      expect_gateway_failed(described_class.new.call)
    end

    context 'with support_unencrypted_data on for the whole app' do
      around do |example|
        previous = ActiveRecord::Encryption.config.support_unencrypted_data
        ActiveRecord::Encryption.config.support_unencrypted_data = true
        example.run
      ensure
        ActiveRecord::Encryption.config.support_unencrypted_data = previous
      end

      it 'still fails the gateway' do
        expect_gateway_failed(described_class.new.call)
      end
    end

    context 'when no encryption keys are configured' do
      before do
        allow(Rails.configuration.active_record.encryption).to receive(:include?).and_call_original
        allow(Rails.configuration.active_record.encryption).to receive(:include?).with(:primary_key).and_return(false)
      end

      it 'still fails the gateway' do
        expect_gateway_failed(described_class.new.call)
      end
    end
  end
end
