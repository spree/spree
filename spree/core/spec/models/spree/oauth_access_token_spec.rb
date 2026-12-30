require 'spec_helper'

RSpec.describe Spree::OauthAccessToken do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:application) do
    store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://example.test/cb', confidential: false)
  end
  let(:owner) { { resource_owner_type: admin.class.polymorphic_name, resource_owner_id: admin.id } }
  let(:replaced) do
    described_class.create!(application: application, **owner, scopes: 'read_products',
                            expires_in: 3600, use_refresh_token: true)
  end

  def refresh
    described_class.create!(application: application, **owner, scopes: 'read_products',
                            expires_in: 3600, use_refresh_token: true,
                            previous_refresh_token: replaced.refresh_token)
  end

  describe '#store' do
    it 'is the store of a registered client when none is named' do
      expect(replaced.store_id).to eq(store.id)
    end

    # Written by a version that did not record the store yet.
    it "falls back to the client's for an older token" do
      replaced.update_column(:store_id, nil)

      expect(replaced.reload.store).to eq(store)
      expect(described_class.for_store(store)).to include(replaced)
    end

    # Its client may still name another store, which was never approved.
    it "does not fall back to the client's when its own store was deleted" do
      other = create_store(name: 'Deleted', url: 'deleted.example.com', code: "deleted-#{SecureRandom.hex(4)}")
      replaced.update_column(:store_id, other.id)
      other.update_column(:deleted_at, Time.current)

      expect(described_class.find(replaced.id).store).to be_nil
    end
  end

  describe '.by_token' do
    # There is no replica here, so a lookup sent to one raises.
    it 'reads the primary, so that a token just revoked is refused at once' do
      token = replaced.plaintext_token
      replaced.revoke

      found = ActiveRecord::Base.connected_to(role: :reading) { described_class.by_token(token) }

      expect(found).to eq(replaced)
      expect(found).not_to be_accessible
    end
  end

  describe 'a refresh' do
    it 'issues a token while the one it replaces is live' do
      expect(refresh).to be_persisted
    end

    # A refresh checked before a password change revoked the person's
    # tokens must not issue one after it.
    it 'is refused once the token it replaces was revoked' do
      replaced
      admin.revoke_oauth_access!

      expect { refresh }.to raise_error(Doorkeeper::Errors::InvalidGrantReuse)
      expect(described_class.where(previous_refresh_token: replaced.refresh_token)).to be_empty
    end
  end
end
