require 'spec_helper'

RSpec.describe Spree::ApiKey, type: :model do
  use_record_fixtures

  let(:store) { spree_stores(:other) }
  let(:api_key) { Spree::ApiKey.create!(name: 'API key 1', key_type: 'publishable', server_side: false, store: store) }

  describe 'validations' do
    it 'requires a name unique among the store\'s active keys' do
      store = Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
      existing = Spree::ApiKey.create!(key_type: 'publishable', server_side: false, name: 'Storefront', store: store)

      expect(Spree::ApiKey.new(key_type: 'publishable', server_side: false, name: 'Storefront', store: store)).not_to be_valid
      expect(Spree::ApiKey.new(
               key_type: 'publishable',
               server_side: false,
               name: 'Storefront',
               store: Spree::Store.create!(name: 'Other Store 2', code: 'other-2', url: 'other2.example.com',
                                           mail_from_address: 'no-reply@example.com',
                                           default_currency: 'USD', supported_currencies: 'USD,EUR,GBP')
             )).to be_valid

      existing.revoke!
      expect(Spree::ApiKey.new(key_type: 'publishable', server_side: false, name: 'Storefront', store: store)).to be_valid
    end

    it 'still saves a key that shared its name before the rule existed' do
      store = Spree::Store.create!(
        name: 'Other Store 3',
        code: 'other-3',
        url: 'other3.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
      Spree::ApiKey.create!(key_type: 'publishable', server_side: false, name: 'Storefront', store: store)
      older = Spree::ApiKey.create!(key_type: 'publishable', server_side: false, name: 'Storefront (old)', store: store)
      older.update_column(:name, 'Storefront')

      expect { older.revoke! }.not_to raise_error
      expect(older.reload.revoked_at).to be_present
    end

    it 'requires key_type to be publishable or secret' do
      api_key.key_type = 'invalid'
      expect(api_key).not_to be_valid
      expect(api_key.errors[:key_type]).to be_present
    end

    it 'requires unique token for publishable keys' do
      duplicate = Spree::ApiKey.new(
        name: 'API key 8',
        server_side: false,
        key_type: 'publishable',
        store: store,
        token: api_key.token
      )
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:token]).to be_present
    end

    it 'validates token_digest presence for secret keys' do
      key = described_class.new(name: 'test', key_type: 'secret', store: store)
      # Skip the generate_token callback to test the validation directly
      key.instance_variable_set(:@_generate_token_called, true)
      described_class.skip_callback(:validation, :before, :generate_token, raise: false)
      expect(key).not_to be_valid
      expect(key.errors[:token_digest]).to be_present
    ensure
      described_class.set_callback(:validation, :before, :generate_token, on: :create)
    end

    it 'validates token_prefix presence for secret keys' do
      key = described_class.new(name: 'test', key_type: 'secret', store: store)
      key.token_digest = 'some_digest'
      described_class.skip_callback(:validation, :before, :generate_token, raise: false)
      expect(key).not_to be_valid
      expect(key.errors[:token_prefix]).to be_present
    ensure
      described_class.set_callback(:validation, :before, :generate_token, on: :create)
    end
  end

  describe 'token generation' do
    context 'publishable keys' do
      it 'generates token on create' do
        new_key = Spree::ApiKey.new(name: 'API key 9', server_side: false, key_type: 'publishable', store: store, token: nil)
        new_key.save!
        expect(new_key.token).to be_present
      end

      it 'generates publishable key with pk_ prefix' do
        key = Spree::ApiKey.create!(name: 'API key 10', server_side: false, key_type: 'publishable', store: store)
        expect(key.token).to start_with('pk_')
      end

      it 'generates token of correct length' do
        expect(api_key.token.length).to eq(3 + Spree::ApiKey::TOKEN_LENGTH)
      end

      it 'returns token as plaintext_token' do
        key = Spree::ApiKey.create!(name: 'API key 11', server_side: false, key_type: 'publishable', store: store)
        expect(key.plaintext_token).to eq(key.token)
      end

      it 'does not set token_digest' do
        key = Spree::ApiKey.create!(name: 'API key 12', server_side: false, key_type: 'publishable', store: store)
        expect(key.token_digest).to be_nil
      end
    end

    context 'secret keys' do
      it 'generates secret key with sk_ prefix in plaintext_token' do
        key = Spree::ApiKey.create!(
          name: 'API key 13',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store
        )
        expect(key.plaintext_token).to start_with('sk_')
      end

      it 'does not store plaintext token in token column' do
        key = Spree::ApiKey.create!(
          name: 'API key 14',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store
        )
        expect(key.token).to be_nil
      end

      it 'stores token_digest as HMAC-SHA256 hex' do
        key = Spree::ApiKey.create!(
          name: 'API key 15',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store
        )
        expected_digest = OpenSSL::HMAC.hexdigest('SHA256', Rails.application.secret_key_base, key.plaintext_token)
        expect(key.token_digest).to eq(expected_digest)
      end

      it 'stores first 12 chars as token_prefix' do
        key = Spree::ApiKey.create!(
          name: 'API key 16',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store
        )
        expect(key.token_prefix).to eq(key.plaintext_token[0, 12])
      end

      it 'generates plaintext_token of correct length' do
        key = Spree::ApiKey.create!(
          name: 'API key 17',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store
        )
        expect(key.plaintext_token.length).to eq(3 + Spree::ApiKey::TOKEN_LENGTH)
      end

      it 'plaintext_token is not available on fresh load from database' do
        key = Spree::ApiKey.create!(
          name: 'API key 18',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store
        )
        reloaded_key = described_class.find(key.id)
        expect(reloaded_key.plaintext_token).to be_nil
      end
    end
  end

  describe 'scopes' do
    let!(:publishable_key) do
      Spree::ApiKey.create!(
        name: 'API key 19',
        server_side: false,
        key_type: 'publishable',
        store: store
      )
    end
    let!(:secret_key) do
      Spree::ApiKey.create!(
        name: 'API key 20',
        server_side: false,
        key_type: 'secret',
        scopes: ['write_all'],
        store: store
      )
    end
    let!(:revoked_key) do
      Spree::ApiKey.create!(
        name: 'API key 21',
        key_type: 'publishable',
        server_side: false,
        revoked_at: Time.current,
        store: store
      )
    end

    describe '.active' do
      it 'returns only non-revoked keys' do
        expect(described_class.active).to include(publishable_key, secret_key)
        expect(described_class.active).not_to include(revoked_key)
      end
    end

    describe '.revoked' do
      it 'returns only revoked keys' do
        expect(described_class.revoked).to include(revoked_key)
        expect(described_class.revoked).not_to include(publishable_key, secret_key)
      end
    end

    describe '.publishable' do
      it 'returns only publishable keys' do
        expect(described_class.publishable).to include(publishable_key)
        expect(described_class.publishable).not_to include(secret_key)
      end
    end

    describe '.secret' do
      it 'returns only secret keys' do
        expect(described_class.secret).to include(secret_key)
        expect(described_class.secret).not_to include(publishable_key)
      end
    end

  end

  describe '#publishable?' do
    it 'returns true for publishable key' do
      key = Spree::ApiKey.new(name: 'API key 22', server_side: false, key_type: 'publishable')
      expect(key.publishable?).to be true
    end

    it 'returns false for secret key' do
      key = Spree::ApiKey.new(name: 'API key 23', server_side: false, key_type: 'secret', scopes: ['write_all'])
      expect(key.publishable?).to be false
    end
  end

  describe '#secret?' do
    it 'returns true for secret key' do
      key = Spree::ApiKey.new(name: 'API key 24', server_side: false, key_type: 'secret', scopes: ['write_all'])
      expect(key.secret?).to be true
    end

    it 'returns false for publishable key' do
      key = Spree::ApiKey.new(name: 'API key 25', server_side: false, key_type: 'publishable')
      expect(key.secret?).to be false
    end
  end

  describe '#active?' do
    it 'returns true for non-revoked key' do
      expect(api_key.active?).to be true
    end

    it 'returns false for revoked key' do
      api_key.revoke!
      expect(api_key.active?).to be false
    end
  end

  describe '#created_by_ip_address' do
    it 'is encrypted at rest' do
      key = Spree::ApiKey.create!(
        name: 'API key 26',
        server_side: false,
        key_type: 'secret',
        scopes: ['write_all'],
        store: store,
        created_by_ip_address: '203.0.113.7'
      )

      # Read past the model, which would decrypt.
      raw = described_class.connection.select_value("SELECT created_by_ip_address FROM #{described_class.table_name} WHERE id = #{key.id}")
      expect(raw).not_to include('203.0.113.7')
      expect(key.reload.created_by_ip_address).to eq('203.0.113.7')
    end
  end

  describe 'admin notification' do
    let!(:admin) { spree_admin_users(:admin) }
    let!(:second_admin) { spree_admin_users(:other_admin) }

    before do
      [admin, second_admin].each do |user|
        Spree::RoleUser.create!(user: user, role: Spree::Role.default_admin_role(store))
      end
    end

    it 'emails every store admin when a secret key is created' do
      notice = hash_including('name' => 'Warehouse')

      expect {
        Spree::ApiKey.create!(server_side: false, key_type: 'secret', scopes: ['write_all'], store: store, name: 'Warehouse')
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :secret_key_created).with(store, notice, admin).
        and have_enqueued_mail(Spree::ApiKeyMailer, :secret_key_created).with(store, notice, second_admin)
    end

    # The job carries a copy of the key, so deleting the key before the job
    # runs cannot suppress the notice.
    it 'still sends the notice when the key is deleted before the job runs' do
      deliveries = ActionMailer::Base.deliveries
      Spree::ApiKey.create!(
        server_side: false,
        key_type: 'secret',
        scopes: ['write_all'],
        store: store,
        name: 'Short-lived'
      ).destroy!
      expect(deliveries).to be_empty

      perform_enqueued_jobs

      expect(deliveries.size).to eq(2)
      expect(email_body(deliveries.last)).to include('Short-lived')
    end

    it 'keeps the IP address encrypted in the job arguments' do
      Spree::ApiKey.create!(
        name: 'API key 29',
        server_side: false,
        key_type: 'secret',
        scopes: ['write_all'],
        store: store,
        created_by_ip_address: '203.0.113.7'
      )

      arguments = ActiveJob::Base.queue_adapter.enqueued_jobs.map { |job| job['arguments'].to_json }
      expect(arguments).to all(satisfy { |json| json.exclude?('203.0.113.7') })
    end

    it 'still notifies the other admins when one enqueue fails, reporting the error' do
      error = StandardError.new('queue down')
      allow(Spree::ApiKeyMailer).to receive(:secret_key_created).and_call_original
      allow(Spree::ApiKeyMailer).to receive(:secret_key_created).with(anything, anything, admin).and_raise(error)
      allow(Rails.error).to receive(:report)

      expect {
        Spree::ApiKey.create!(name: 'API key 30', server_side: false, key_type: 'secret', scopes: ['write_all'], store: store)
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :secret_key_created).with(anything, anything, second_admin)
      expect(Rails.error).to have_received(:report).with(error, source: 'spree.api_keys')
    end

    it 'skips staff without the admin role and admins of other stores' do
      Spree::RoleUser.create!(
        user: Spree.admin_user_class.create!(email: 'manager@example.com', password: 'secret123'),
        role: Spree::Role.create!(name: 'Manager', resource: store)
      )
      Spree::RoleUser.create!(
        user: Spree.admin_user_class.create!(email: 'elsewhere@example.com', password: 'secret123'),
        role: Spree::Role.default_admin_role(@default_store)
      )

      expect {
        Spree::ApiKey.create!(name: 'API key 31', server_side: false, key_type: 'secret', scopes: ['write_all'], store: store)
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :secret_key_created).twice
    end

    it 'emails every store admin when a server-side publishable key is created' do
      expect {
        Spree::ApiKey.create!(key_type: 'publishable', server_side: true, store: store, name: 'Storefront')
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_created).with(store, hash_including('name' => 'Storefront'), admin).
        and have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_created).with(store, anything, second_admin)
    end

    it 'emails every store admin when an existing key is made server-side' do
      key = Spree::ApiKey.create!(key_type: 'publishable', server_side: false, store: store, name: 'Storefront')

      expect {
        key.update!(server_side: true)
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled).with(store, hash_including('name' => 'Storefront'), admin).
        and have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled).with(store, anything, second_admin)
    end

    it 'still emails when the key is saved again in the same transaction' do
      key = Spree::ApiKey.create!(key_type: 'publishable', server_side: false, store: store, name: 'Storefront')

      expect {
        described_class.transaction do
          key.update!(server_side: true)
          key.update!(name: 'Storefront (server)')
        end
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled).with(store, anything, admin)
    end

    it 'sends no enable email for a key created server-side and saved again' do
      expect {
        described_class.transaction do
          key = Spree::ApiKey.create!(
            name: "API key #{SecureRandom.hex(3)}",
            key_type: 'publishable',
            store: store,
            server_side: false
          )
          key.update!(server_side: true)
        end
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled)
    end

    it 'sends no enable email for a key created and switched on through another instance' do
      expect {
        described_class.transaction do
          key = Spree::ApiKey.create!(
            name: "API key #{SecureRandom.hex(3)}",
            key_type: 'publishable',
            store: store,
            server_side: false
          )
          described_class.find(key.id).update!(server_side: true)
        end
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled)
    end

    it 'still emails when a later savepoint on the key rolls back' do
      key = Spree::ApiKey.create!(key_type: 'publishable', server_side: false, store: store, name: 'Storefront')

      expect {
        described_class.transaction do
          key.update!(server_side: true)
          begin
            described_class.transaction(requires_new: true) { key.update!(name: '') }
          rescue ActiveRecord::RecordInvalid
            key.name = 'Storefront'
          end
        end
      }.to have_enqueued_mail(Spree::ApiKeyMailer, :server_side_key_enabled).with(store, anything, admin)
    end

    it 'sends nothing when the change itself is rolled back in a savepoint' do
      key = Spree::ApiKey.create!(name: 'API key 38', key_type: 'publishable', server_side: false, store: store)

      expect {
        described_class.transaction do
          described_class.transaction(requires_new: true) do
            key.update!(server_side: true)
            raise ActiveRecord::Rollback
          end
          key.update!(name: 'Renamed')
        end
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end

    it 'sends nothing when a revoked key is made server-side' do
      key = Spree::ApiKey.create!(
        name: 'API key 39',
        key_type: 'publishable',
        server_side: false,
        revoked_at: Time.current,
        store: store
      )

      expect { key.update!(server_side: true) }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end

    it 'sends nothing when a key is made browser-safe or renamed' do
      key = Spree::ApiKey.create!(name: 'API key 40', key_type: 'publishable', server_side: true, store: store)

      expect {
        key.update!(server_side: false)
        key.update!(name: 'Renamed')
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end

    it 'sends nothing for a publishable key that is not server-side' do
      expect {
        Spree::ApiKey.create!(name: 'API key 41', key_type: 'publishable', server_side: false, store: store)
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end

    it 'sends nothing for a key minted while setting up the store' do
      expect {
        Spree::ApiKey.create!(
          name: 'API key 42',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: store,
          skip_admin_notification: true
        )
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end

    it 'sends nothing for a publishable key' do
      expect {
        Spree::ApiKey.create!(
          name: 'API key 43',
          server_side: false,
          key_type: 'publishable',
          store: store
        )
      }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end

    it 'sends nothing when an existing secret key changes' do
      key = Spree::ApiKey.create!(name: 'API key 44', server_side: false, key_type: 'secret', scopes: ['write_all'], store: store)

      expect { key.update!(name: 'Renamed') }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
      expect { key.revoke! }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
    end
  end

  describe '#revoke!' do
    it 'sets revoked_at timestamp' do
      expect { api_key.revoke! }.to change { api_key.revoked_at }.from(nil)
    end

    it 'sets revoked_by when user provided' do
      user = spree_customers(:jane)
      api_key.revoke!(user)
      expect(api_key.revoked_by).to eq(user)
    end
  end

  describe '.find_by_secret_token' do
    it 'finds a secret key by its plaintext token' do
      key = Spree::ApiKey.create!(name: 'API key 45', server_side: false, key_type: 'secret', scopes: ['write_all'], store: store)
      found = described_class.find_by_secret_token(key.plaintext_token)
      expect(found).to eq(key)
    end

    it 'returns nil for wrong token' do
      Spree::ApiKey.create!(name: 'API key 46', server_side: false, key_type: 'secret', scopes: ['write_all'], store: store)
      expect(described_class.find_by_secret_token('sk_wrong_token')).to be_nil
    end

    it 'returns nil for blank token' do
      expect(described_class.find_by_secret_token('')).to be_nil
      expect(described_class.find_by_secret_token(nil)).to be_nil
    end

    it 'does not find revoked secret keys' do
      key = Spree::ApiKey.create!(name: 'API key 47', server_side: false, key_type: 'secret', scopes: ['write_all'], store: store)
      plaintext = key.plaintext_token
      key.revoke!
      expect(described_class.find_by_secret_token(plaintext)).to be_nil
    end

    it 'does not find publishable keys' do
      key = Spree::ApiKey.create!(name: 'API key 48', server_side: false, key_type: 'publishable', store: store)
      expect(described_class.find_by_secret_token(key.token)).to be_nil
    end
  end

  describe 'channel binding' do
    let(:channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }

    it 'allows a publishable key bound to a channel of its store' do
      key = Spree::ApiKey.new(name: 'API key 49', server_side: false, key_type: 'publishable', store: store, channel: channel)
      expect(key).to be_valid
    end

    it 'allows an unbound key' do
      key = Spree::ApiKey.new(name: 'API key 50', server_side: false, key_type: 'publishable', store: store)
      expect(key).to be_valid
    end

    it 'rejects a channel on secret keys' do
      key = Spree::ApiKey.new(
        name: 'API key 51',
        server_side: false,
        key_type: 'secret',
        scopes: ['write_all'],
        store: store,
        channel: channel
      )
      expect(key).not_to be_valid
      expect(key.errors[:channel]).to be_present
    end

    it 'rejects a channel belonging to another store' do
      other_store_channel = Spree::Channel.create!(
        name: 'Channel 5',
        code: 'channel-5',
        store: Spree::Store.create!(name: 'Other Store 5', code: 'other-5', url: 'other5.example.com', mail_from_address: 'no-reply@example.com',
                                    default_currency: 'USD', supported_currencies: 'USD,EUR,GBP')
      )
      key = Spree::ApiKey.new(
        name: 'API key 52',
        server_side: false,
        key_type: 'publishable',
        store: store,
        channel: other_store_channel
      )
      expect(key).not_to be_valid
      expect(key.errors[:channel]).to be_present
    end

    it 'is immutable once the key is created' do
      key = Spree::ApiKey.create!(name: 'API key 53', server_side: false, key_type: 'publishable', store: store, channel: channel)
      key.channel = Spree::Channel.create!(name: 'Channel 3', code: 'channel-3', store: store)
      expect(key).not_to be_valid
      expect(key.errors[:channel]).to be_present
    end

    it 'cannot be bound after creation' do
      key = Spree::ApiKey.create!(name: 'API key 54', server_side: false, key_type: 'publishable', store: store)
      key.channel = channel
      expect(key).not_to be_valid
      expect(key.errors[:channel]).to be_present
    end
  end

  describe 'server_side' do
    it 'is on by default for a new publishable key' do
      expect(described_class.create!(store: store, name: 'Storefront', key_type: 'publishable')).to be_server_side
    end

    it 'must be true or false' do
      key = Spree::ApiKey.new(name: 'API key 55', key_type: 'publishable', store: store, server_side: nil)

      expect(key).not_to be_valid
      expect(key.errors[:server_side]).to be_present
    end

    it 'can be created off for a key shipped to a browser' do
      expect(described_class.create!(store: store, name: 'Browser', key_type: 'publishable', server_side: false)).not_to be_server_side
    end

    it 'allows a server-side publishable key' do
      expect(Spree::ApiKey.new(name: 'API key 56', key_type: 'publishable', server_side: true, store: store)).to be_valid
    end

    it 'can be turned on for an existing publishable key' do
      key = Spree::ApiKey.create!(name: 'API key 57', server_side: false, key_type: 'publishable', store: store)
      expect(key.update(server_side: true)).to be(true)
    end

    it 'can be turned off again' do
      key = Spree::ApiKey.create!(name: 'API key 58', key_type: 'publishable', server_side: true, store: store)
      expect(key.update(server_side: false)).to be(true)
    end

    it 'still lets a server-side key be revoked' do
      key = Spree::ApiKey.create!(name: 'API key 59', key_type: 'publishable', server_side: true, store: store)
      expect { key.revoke! }.not_to raise_error
    end
  end

  describe 'scopes (Admin API authorization)' do
    describe 'validation' do
      it 'requires scopes for secret keys' do
        key = Spree::ApiKey.new(name: 'API key 60', server_side: false, key_type: 'secret', store: store, scopes: [])
        expect(key).not_to be_valid
        expect(key.errors[:scopes]).to be_present
      end

      it 'rejects unknown scopes for secret keys' do
        key = Spree::ApiKey.new(
          name: 'API key 61',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[read_orders bogus_scope]
        )
        expect(key).not_to be_valid
        expect(key.errors[:scopes].join).to include('bogus_scope')
      end

      it 'accepts known scopes for secret keys' do
        key = Spree::ApiKey.new(
          name: 'API key 62',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[read_orders write_customers]
        )
        expect(key).to be_valid
      end

      it 'does not require scopes for publishable keys' do
        key = Spree::ApiKey.new(name: 'API key 63', server_side: false, key_type: 'publishable', store: store, scopes: [])
        expect(key).to be_valid
      end

      it 'filters out blank values from the scopes array (sentinel from form hidden field)' do
        key = Spree::ApiKey.new(
          name: 'API key 64',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['', 'read_orders']
        )
        expect(key.scopes).to eq(['read_orders'])
        expect(key).to be_valid
      end

      it 'allows revoking a key minted under an older scope vocabulary' do
        key = Spree::ApiKey.create!(
          name: 'API key 65',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )
        key.update_column(:scopes, %w[read_orders read_exports]) # legacy row, since-removed scope

        expect { key.reload.revoke! }.to change { key.reload.revoked_at }.from(nil)
      end

      it 'still enforces the vocabulary when scopes themselves change' do
        key = Spree::ApiKey.create!(
          name: 'API key 66',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )
        key.update_column(:scopes, %w[read_exports])

        key.reload.scopes = %w[read_exports read_products]
        expect(key).not_to be_valid
        expect(key.errors[:scopes].join).to include('read_exports')
      end
    end

    describe 'immutability' do
      it 'rejects changing scopes on a persisted secret key' do
        key = Spree::ApiKey.create!(
          name: 'API key 67',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )

        key.scopes = %w[read_orders write_orders]
        expect(key).not_to be_valid
        expect(key.errors[:scopes].join).to include('cannot be changed')
      end

      it 'does not allow widening scopes via update' do
        key = Spree::ApiKey.create!(
          name: 'API key 68',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )

        expect(key.update(scopes: ['write_all'])).to be false
        expect(key.reload.scopes).to eq(['read_orders'])
      end

      it 'allows editing the name without touching scopes' do
        key = Spree::ApiKey.create!(
          name: 'API key 69',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )

        expect(key.update(name: 'Renamed key')).to be true
        expect(key.reload.name).to eq('Renamed key')
      end

      it 'allows revoking without re-validating scope immutability' do
        key = Spree::ApiKey.create!(
          name: 'API key 70',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_orders']
        )

        expect { key.revoke! }.to change { key.reload.revoked_at }.from(nil)
      end

      it 'does not apply to publishable keys' do
        key = Spree::ApiKey.create!(name: 'API key 71', server_side: false, key_type: 'publishable', store: store)

        key.scopes = ['read_orders']
        expect(key).to be_valid
      end
    end

    describe '#has_scope?' do
      it 'returns true for an exact scope match' do
        key = Spree::ApiKey.new(name: 'API key 72', server_side: false, key_type: 'secret', store: store, scopes: ['read_orders'])
        expect(key.has_scope?('read_orders')).to be true
      end

      it 'returns false for a scope not granted' do
        key = Spree::ApiKey.new(name: 'API key 73', server_side: false, key_type: 'secret', store: store, scopes: ['read_orders'])
        expect(key.has_scope?('write_orders')).to be false
        expect(key.has_scope?('read_customers')).to be false
      end

      it 'treats write_X as implying read_X' do
        key = Spree::ApiKey.new(
          name: 'API key 74',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['write_orders']
        )
        expect(key.has_scope?('read_orders')).to be true
        expect(key.has_scope?('write_orders')).to be true
      end

      it 'expands read_all to every read_* scope' do
        key = Spree::ApiKey.new(name: 'API key 75', server_side: false, key_type: 'secret', store: store, scopes: ['read_all'])
        expect(key.has_scope?('read_orders')).to be true
        expect(key.has_scope?('read_customers')).to be true
        expect(key.has_scope?('write_orders')).to be false
      end

      it 'expands write_all to every read_* and write_* scope' do
        key = Spree::ApiKey.new(name: 'API key 76', server_side: false, key_type: 'secret', store: store, scopes: ['write_all'])
        expect(key.has_scope?('read_orders')).to be true
        expect(key.has_scope?('write_orders')).to be true
        expect(key.has_scope?('write_customers')).to be true
      end
    end
  end
end
