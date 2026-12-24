require 'spec_helper'

describe Spree::ApiKeyMailer, type: :mailer do
  let(:store) { @default_store }
  let(:creator) do
    Spree.admin_user_class.create!(
      email: 'admin1@example.com',
      password: 'secret123',
      first_name: 'Damian',
      last_name: 'Smith'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
  end
  let(:admin_user) do
    Spree.admin_user_class.create!(
      password: 'secret123',
      last_name: 'Admin',
      email: 'owner@example.com',
      first_name: 'Alex'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
  end
  let(:api_key) do
    Spree::ApiKey.create!(
      server_side: false,
      key_type: 'secret',
      store: store,
      name: 'Mac Mini',
      scopes: %w[read_orders],
      created_by: creator,
      created_by_ip_address: '203.0.113.7'
    )
  end

  describe '#secret_key_created' do
    let(:message) { described_class.secret_key_created(store, described_class.notice_for(api_key), admin_user) }

    it 'sends to the admin with the store in the subject' do
      expect(message.to).to eq(['owner@example.com'])
      expect(message.subject).to eq("New Admin API key created in #{store.name}")
    end

    it 'names the key, its creator, its scopes and where the request came from' do
      body = email_body(message)

      expect(body).to include('Hi Alex,')
      expect(body).to include('Damian Smith created a new Admin API key named &quot;Mac Mini&quot;')
      expect(body).to include("#{api_key.token_prefix}…")
      expect(body).to include('read_orders')
      expect(body).to include('203.0.113.7')
    end

    it 'never carries the secret token' do
      expect(email_body(message)).not_to include(api_key.plaintext_token)
    end

    it "links to the store's API keys in the dashboard" do
      allow(Spree::Stores::DashboardUrl).to receive(:call).with(store: store).and_return('https://admin.example.com')

      expect(email_body(message)).to include("https://admin.example.com/#{store.prefixed_id}/settings/api-keys")
    end

    it "shows the creation time in the store's time zone" do
      la_store = Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        preferred_timezone: 'America/Los_Angeles'
      )
      key = Spree::ApiKey.create!(
        server_side: false,
        key_type: 'secret',
        scopes: ['write_all'],
        store: la_store,
        name: 'LA key',
        created_at: Time.utc(2026, 11, 23, 1, 30)
      )

      expect(email_body(described_class.secret_key_created(la_store, described_class.notice_for(key), admin_user))).to include('2026-11-22 17:30 PST')
    end

    it 'still reads well without a creator or an IP address' do
      api_key.update_columns(created_by_id: nil, created_by_type: nil, created_by_ip_address: nil)

      body = email_body(described_class.secret_key_created(store, described_class.notice_for(api_key.reload), admin_user))

      expect(body).to include('A new Admin API key named &quot;Mac Mini&quot; was created')
      expect(body).not_to include('IP address')
    end
  end

  describe '#server_side_key_created' do
    let(:api_key) do
      Spree::ApiKey.create!(
        key_type: 'publishable',
        server_side: true,
        store: store,
        name: 'Storefront',
        created_by: creator,
        created_by_ip_address: '203.0.113.7'
      )
    end
    let(:message) { described_class.server_side_key_created(store, described_class.notice_for(api_key), admin_user) }

    it 'names the key and warns what it can do' do
      body = email_body(message)

      expect(message.to).to eq(['owner@example.com'])
      expect(message.subject).to eq("New server-side Store API key created in #{store.name}")
      expect(body).to include('Damian Smith created a new server-side Store API key named &quot;Storefront&quot;')
      expect(body).to include('rate limits it under')
      expect(body).to include('203.0.113.7')
      expect(body).not_to include(api_key.plaintext_token)
    end
  end

  describe '#server_side_key_enabled' do
    let(:api_key) { Spree::ApiKey.create!(key_type: 'publishable', server_side: true, store: store, name: 'Storefront') }
    let(:message) { described_class.server_side_key_enabled(store, described_class.notice_for(api_key), admin_user) }

    it 'names the key and says it was made server-side' do
      expect(message.subject).to eq("Store API key made server-side in #{store.name}")
      expect(email_body(message)).to include('The Store API key named &quot;Storefront&quot;', 'was made server-side')
    end

    it 'names who made the change' do
      api_key.changed_by = admin_user
      expect(email_body(message)).to include('Changed by', admin_user.actor_label)
    end
  end
end
