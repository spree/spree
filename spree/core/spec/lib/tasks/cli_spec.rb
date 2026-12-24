require 'spec_helper'
require 'rake'

describe 'spree:cli:create_api_key' do
  use_record_fixtures

  subject { Rake::Task[task_name] }

  let(:task_name) { 'spree:cli:create_api_key' }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'cli.rake') unless Rake::Task.task_defined?('spree:cli:list_api_keys')
  end

  before { subject.reenable }

  let!(:store) do
    Spree::Store.default || Spree::Store.create!(
      name: 'Other Store 1',
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      default: true
    )
  end

  around do |example|
    env.each { |key, value| ENV[key] = value }
    example.run
  ensure
    env.each_key { |key| ENV.delete(key) }
  end

  context 'with KEY_TYPE=secret' do
    let(:env) { { 'NAME' => 'CI key', 'KEY_TYPE' => 'secret', 'SCOPES' => 'read_orders, write_promotions' } }

    it 'mints a secret key with the scopes from SCOPES and prints its plaintext token' do
      expect do
        expect { subject.invoke }.to output(/\Ask_/).to_stdout
      end.to change { store.api_keys.secret.count }.by(1)

      key = store.api_keys.secret.order(:created_at).last
      expect(key.name).to eq('CI key')
      expect(key.scopes).to eq(%w[read_orders write_promotions])
    end

    context 'with store admins' do
      # One of the two fixture admins, so one email.
      before { spree_role_users(:other_admin).destroy! }

      it 'emails them about the new key' do
        expect { subject.invoke }.to output.to_stdout.and have_enqueued_mail(Spree::ApiKeyMailer, :secret_key_created)
      end

      context 'with SKIP_ADMIN_NOTIFICATION=true' do
        let(:env) { super().merge('SKIP_ADMIN_NOTIFICATION' => 'true') }

        it 'sends no email' do
          expect { expect { subject.invoke }.to output.to_stdout }.not_to have_enqueued_mail(Spree::ApiKeyMailer)
        end
      end
    end

    context 'when an active key already carries the name' do
      let!(:previous) do
        Spree::ApiKey.create!(
          server_side: false,
          key_type: 'secret',
          name: 'CI key',
          store: store,
          scopes: %w[read_all]
        )
      end

      it 'refuses, since names are unique among a store\'s active keys' do
        expect { subject.invoke }.to raise_error(ActiveRecord::RecordInvalid, /Name/)
      end

      context 'with REPLACE=true' do
        let(:env) { super().merge('REPLACE' => 'true') }

        it 'leaves the previous key usable when the replacement cannot be created' do
          allow_any_instance_of(Spree::ApiKey).to receive(:save!).and_raise(
            ActiveRecord::RecordInvalid.new(Spree::ApiKey.new)
          )

          expect { subject.invoke }.to raise_error(ActiveRecord::RecordInvalid)
          # The revoke rolled back with the failed create, so the operator
          # still has a working key.
          expect(previous.reload.revoked_at).to be_nil
        end

        it 'revokes the previous key and mints the new one' do
          expect { subject.invoke }.to output(/\Ask_/).to_stdout

          expect(previous.reload.revoked_at).to be_present
          expect(store.api_keys.active.where(name: 'CI key').count).to eq(1)
        end
      end
    end

    context 'without SCOPES' do
      let(:env) { { 'NAME' => 'CI key', 'KEY_TYPE' => 'secret' } }

      it 'fails the scope presence validation' do
        expect { subject.invoke }.to raise_error(ActiveRecord::RecordInvalid, /Scopes/)
      end
    end
  end

  context 'with KEY_TYPE=publishable' do
    let(:env) { { 'NAME' => 'Storefront', 'KEY_TYPE' => 'publishable' } }

    it 'mints a publishable key without requiring SCOPES' do
      expect do
        expect { subject.invoke }.to output(/\Apk_/).to_stdout
      end.to change { store.api_keys.publishable.count }.by(1)

      expect(store.api_keys.publishable.order(:created_at).last.scopes).to eq([])
    end
  end
end

describe 'spree:cli:list_api_keys' do
  use_record_fixtures

  subject { Rake::Task['spree:cli:list_api_keys'] }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'cli.rake') unless Rake::Task.task_defined?('spree:cli:list_api_keys')
  end

  before { subject.reenable }

  let!(:store) do
    Spree::Store.default || Spree::Store.create!(
      name: 'Other Store 2',
      code: 'other-2',
      url: 'other2.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      default: true
    )
  end

  it 'prints one row per key, with line breaks in a name turned into spaces' do
    key = Spree::ApiKey.create!(server_side: false, key_type: 'publishable', name: "Ops|EU\r\nnight shift", store: store)

    expect { subject.invoke }.to output(
      /^#{key.prefixed_id}\|Ops\|EU night shift\|publishable\|#{key.token}\|[^|\n]+\|active$/
    ).to_stdout
  end
end
