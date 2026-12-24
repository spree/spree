require 'spec_helper'

RSpec.describe Spree::RefreshToken, type: :model do
  use_record_fixtures

  let(:user) { spree_customers(:jane) }

  describe 'validations' do
    it 'requires an audience on create' do
      token = described_class.new(user: user, expires_at: 30.days.from_now)

      expect(token).not_to be_valid
      expect(token.errors[:audience]).to be_present
    end

    # Rows minted before the column existed stay loadable and saveable — they
    # are unredeemable at every refresh endpoint, which is enough.
    it 'tolerates a legacy row with no audience on update' do
      token = described_class.create!(user: user, audience: 'store_api', expires_at: 30.days.from_now)
      token.update_column(:audience, nil)

      expect(token.reload.update(ip_address: '10.0.0.1')).to be(true)
    end
  end

  describe '.create_for' do
    it 'creates a refresh token for a user' do
      token = described_class.create_for(user, audience: 'store_api')

      expect(token).to be_persisted
      expect(token.user).to eq(user)
      expect(token.token).to be_present
      expect(token.expires_at).to be > Time.current
    end

    it 'stores request env data' do
      token = described_class.create_for(user, audience: 'store_api', request_env: {
        ip_address: '192.168.1.1',
        user_agent: 'Mozilla/5.0'
      })

      expect(token.ip_address).to eq('192.168.1.1')
      expect(token.user_agent).to eq('Mozilla/5.0')
    end

    it 'sets default 30-day expiry' do
      token = described_class.create_for(user, audience: 'store_api')

      expect(token.expires_at).to be_within(1.minute).of(30.days.from_now)
    end

    it 'encrypts the IP address at rest' do
      token = described_class.create_for(user, audience: 'store_api',
                                               request_env: { ip_address: '203.0.113.7', user_agent: 'Mozilla/5.0 Firefox/131.0' })

      # Read past the model, which would decrypt.
      raw = described_class.connection.select_value("SELECT ip_address FROM spree_refresh_tokens WHERE id = #{token.id}")
      expect(raw).not_to include('203.0.113.7')
      expect(token.reload.ip_address).to eq('203.0.113.7')
      expect(token.user_agent).to eq('Mozilla/5.0 Firefox/131.0')
    end

    # A sign-in checked the old password, and the change committed before
    # its session was created: the revocation had nothing to delete yet.
    it 'refuses a session for a password changed since it was checked' do
      authenticated = Spree.customer_class.find(user.id)
      user.update!(password: 'N3w-passw0rd!secret', password_confirmation: 'N3w-passw0rd!secret')

      expect { described_class.create_for(authenticated, audience: 'store_api') }.
        to raise_error(described_class::CredentialsChanged)
      expect(described_class.where(user: user)).to be_empty
    end
  end

  describe '#expired?' do
    it 'returns false for active tokens' do
      token = described_class.create_for(user, audience: 'store_api')
      expect(token.expired?).to be false
    end

    it 'returns true for expired tokens' do
      token = described_class.create_for(user, audience: 'store_api')
      token.update_column(:expires_at, 1.hour.ago)
      expect(token.expired?).to be true
    end
  end

  describe '#rotate!' do
    let!(:original_token) { described_class.create_for(user, audience: 'store_api') }

    it 'replaces the original token with a new one for the same user' do
      new_token = nil
      expect { new_token = original_token.rotate! }.not_to change(described_class, :count)

      expect(described_class.find_by(id: original_token.id)).to be_nil
      expect(new_token).to be_persisted
      expect(new_token.token).not_to eq(original_token.token)
      expect(new_token.user).to eq(user)
    end

    it 'accepts new request env' do
      new_token = original_token.rotate!(request_env: {
        ip_address: '10.0.0.1',
        user_agent: 'NewBrowser/1.0'
      })
      expect(new_token.ip_address).to eq('10.0.0.1')
      expect(new_token.user_agent).to eq('NewBrowser/1.0')
    end

    # A refresh that loaded the token before the account was signed out
    # must not mint a new session after it.
    it 'mints nothing for a token revoked since it was loaded' do
      described_class.revoke_all_for(user)

      expect { expect(original_token.rotate!).to be_nil }.not_to change(described_class, :count)
    end

    # An email change revokes the account's tokens while holding its row, so
    # a rotation waits for it instead of slipping a replacement past it.
    it "locks the account's row before consuming the token" do
      allow(original_token.user).to receive(:lock!).and_call_original

      original_token.rotate!

      expect(original_token.user).to have_received(:lock!)
    end
  end

  describe 'scopes' do
    let!(:active_token) { described_class.create_for(user, audience: 'store_api') }
    let!(:expired_token) do
      t = described_class.create_for(user, audience: 'store_api')
      t.update_column(:expires_at, 1.day.ago)
      t
    end

    describe '.active' do
      it 'returns only non-expired tokens' do
        expect(described_class.active).to include(active_token)
        expect(described_class.active).not_to include(expired_token)
      end
    end

    describe '.expired' do
      it 'returns only expired tokens' do
        expect(described_class.expired).to include(expired_token)
        expect(described_class.expired).not_to include(active_token)
      end
    end
  end

  describe '.revoke_all_for' do
    it 'deletes all tokens for a user' do
      described_class.create_for(user, audience: 'store_api')
      described_class.create_for(user, audience: 'store_api')

      expect {
        described_class.revoke_all_for(user)
      }.to change(described_class, :count).by(-2)
    end

    it 'does not delete tokens for other users' do
      other_user = spree_customers(:sam)
      described_class.create_for(user, audience: 'store_api')
      other_token = described_class.create_for(other_user, audience: 'store_api')

      described_class.revoke_all_for(user)

      expect(described_class.find_by(id: other_token.id)).to be_present
    end
  end

  describe '.cleanup_expired!' do
    it 'deletes expired tokens' do
      active = described_class.create_for(user, audience: 'store_api')
      expired = described_class.create_for(user, audience: 'store_api')
      expired.update_column(:expires_at, 1.day.ago)

      described_class.cleanup_expired!

      expect(described_class.find_by(id: active.id)).to be_present
      expect(described_class.find_by(id: expired.id)).to be_nil
    end
  end
end
