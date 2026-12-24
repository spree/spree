require 'spec_helper'

describe Spree::UserIdentity, type: :model do
  use_record_fixtures

  describe 'validations' do
    subject { Spree::UserIdentity.new(user: spree_customers(:jane), provider: 'email', uid: 'user_1') }

    it 'validates provider is a registered authentication strategy' do
      identity = Spree::UserIdentity.new(user: spree_customers(:sam), uid: 'user_2', provider: 'unsupported')
      expect(identity).not_to be_valid
      expect(identity.errors[:provider]).to include('is not included in the list')
    end

    it 'accepts a provider registered only for the Seller API' do
      Spree.seller_authentication_strategies.add(:seller_sso, Class.new)
      expect(Spree::UserIdentity.new(user: spree_customers(:sam), uid: 'user_3', provider: 'seller_sso')).to be_valid
    ensure
      Spree.seller_authentication_strategies.remove(:seller_sso)
    end

    describe 'uniqueness validation' do
      let(:user) { spree_customers(:sam) }
      let!(:existing_identity) do
        Spree::UserIdentity.create!(user: user, provider: 'email', uid: '12345')
      end

      it 'allows same uid for different providers' do
        Spree.store_authentication_strategies.add(:other, Class.new)
        different_provider = Spree::UserIdentity.new(user: user, provider: 'other', uid: '12345')
        expect(different_provider).to be_valid
      ensure
        Spree.store_authentication_strategies.remove(:other)
      end

      it 'allows same uid for different user types' do
        stub_const('Spree::AdminUser', Class.new(Spree.customer_class))

        different_user_type = Spree::UserIdentity.new(
          user: spree_customers(:ana),
          user_type: 'Spree::AdminUser',
          user_id: user.id,
          provider: 'email',
          uid: '12345'
        )
        expect(different_user_type).to be_valid
      end
    end
  end

  describe 'token encryption' do
    let(:identity) do
      Spree::UserIdentity.create!(
        user: spree_customers(:jane),
        provider: 'email',
        uid: 'user_7',
        access_token: 'plain-access-token',
        refresh_token: 'plain-refresh-token'
      )
    end

    it 'stores the OAuth tokens encrypted' do
      raw = described_class.connection.select_one(
        described_class.where(id: identity.id).select(:access_token, :refresh_token).to_sql
      )

      expect(raw['access_token']).to be_present
      expect(raw['access_token']).not_to include('plain-access-token')
      expect(raw['refresh_token']).to be_present
      expect(raw['refresh_token']).not_to include('plain-refresh-token')
    end

    it 'reads the OAuth tokens back decrypted' do
      reloaded = described_class.find(identity.id)

      expect(reloaded.access_token).to eq('plain-access-token')
      expect(reloaded.refresh_token).to eq('plain-refresh-token')
    end

    it 'still reads tokens stored before encryption was enabled' do
      described_class.where(id: identity.id)
        .update_all("access_token = 'legacy-access-token', refresh_token = 'legacy-refresh-token'")

      reloaded = described_class.find(identity.id)

      expect(reloaded.access_token).to eq('legacy-access-token')
      expect(reloaded.refresh_token).to eq('legacy-refresh-token')
    end
  end

  describe '.find_or_create_from_oauth' do
    let(:provider) { 'email' }
    let(:uid) { '123456789' }
    let(:info) do
      {
        email: 'user@example.com',
        first_name: 'John',
        last_name: 'Doe'
      }
    end
    let(:tokens) do
      {
        access_token: 'access_token_123',
        refresh_token: 'refresh_token_456',
        expires_at: 1.hour.from_now
      }
    end

    context 'with a customer of another store holding the identity' do
      let(:other_store) { spree_stores(:other) }

      before do
        Spree::UserIdentity.create!(
          provider: provider,
          uid: uid,
          user: Spree.customer_class.create!(password: 'secret123', first_name: 'Jane', last_name: 'Doe', store: other_store,
                                             email: 'user@example.com')
        )
      end

      it 'signs a separate customer in to this store' do
        user = described_class.find_or_create_from_oauth(provider: provider, uid: uid, info: info, store: @default_store)

        expect(user.store).to eq(@default_store)
        expect(user.identities.first.store).to eq(@default_store)
        expect(described_class.where(provider: provider, uid: uid).count).to eq(2)
      end
    end

    it 'gives a staff identity no store' do
      identity = Spree::UserIdentity.create!(provider: 'email', uid: 'user_9', user: spree_admin_users(:admin))

      expect(identity.store_id).to be_nil
    end

    context 'when identity does not exist' do
      it 'creates a new user and identity' do
        expect do
          described_class.find_or_create_from_oauth(
            provider: provider,
            uid: uid,
            info: info,
            tokens: tokens
          )
        end.to change(Spree.customer_class, :count).by(1)
           .and change(described_class, :count).by(1)
      end

      it 'sets user attributes from info' do
        user = described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: info,
          tokens: tokens
        )

        expect(user.email).to eq('user@example.com')
        expect(user.first_name).to eq('John')
        expect(user.last_name).to eq('Doe')
      end

      it 'creates identity with tokens' do
        user = described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: info,
          tokens: tokens
        )

        identity = user.identities.first
        expect(identity.provider).to eq('email')
        expect(identity.uid).to eq('123456789')
        expect(identity.access_token).to eq('access_token_123')
        expect(identity.refresh_token).to eq('refresh_token_456')
        expect(identity.expires_at).to be_within(1.second).of(tokens[:expires_at])
      end

      it 'generates temporary email if email is missing' do
        user = described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: info.except(:email),
          tokens: tokens
        )

        expect(user.email).to eq('email-123456789@temporary.example.com')
      end

      it 'uses custom user class when provided' do
        admin_user_class = Spree.admin_user_class

        user = described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: info,
          tokens: tokens,
          user_class: admin_user_class
        )

        expect(user).to be_a(admin_user_class)
      end
    end

    context 'when identity already exists' do
      let!(:user) do
        Spree.customer_class.create!(
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          email: 'existing@example.com'
        )
      end
      let!(:identity) do
        Spree::UserIdentity.create!(
          user: user,
          provider: provider,
          uid: uid,
          access_token: 'old_token',
          refresh_token: 'old_refresh'
        )
      end

      it 'does not create a new user' do
        expect do
          described_class.find_or_create_from_oauth(
            provider: provider,
            uid: uid,
            info: info,
            tokens: tokens
          )
        end.not_to change(Spree.customer_class, :count)
      end

      it 'returns the existing user' do
        result = described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: info,
          tokens: tokens
        )

        expect(result).to eq(user)
      end

      it 'updates identity tokens' do
        described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: info,
          tokens: tokens
        )

        identity.reload
        expect(identity.access_token).to eq('access_token_123')
        expect(identity.refresh_token).to eq('refresh_token_456')
        expect(identity.expires_at).to be_within(1.second).of(tokens[:expires_at])
      end

      it 'updates identity info' do
        described_class.find_or_create_from_oauth(
          provider: provider,
          uid: uid,
          info: { email: 'new@example.com', first_name: 'Jane' },
          tokens: tokens
        )

        identity.reload
        expect(identity.info).to include('email' => 'new@example.com', 'first_name' => 'Jane')
      end
    end

    context 'when a concurrent request creates the identity during the race window' do
      let!(:winner) do
        Spree.customer_class.create!(
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          email: 'winner@example.com'
        )
      end
      let!(:winning_identity) do
        Spree::UserIdentity.create!(user: winner, provider: provider, uid: uid)
      end

      before do
        allow(described_class).to receive(:find_by).and_call_original
        allow(described_class).to receive(:find_by)
          .with(provider: provider, uid: uid, user_type: Spree.customer_class.name)
          .and_return(nil)
        allow(described_class).to receive(:create_user_from_oauth)
          .and_raise(ActiveRecord::RecordNotUnique)
      end

      it 'recovers by returning the winner instead of raising error' do
        result = nil
        expect do
          result = described_class.find_or_create_from_oauth(
            provider: provider,
            uid: uid,
            info: info,
            tokens: tokens
          )
        end.not_to raise_error

        expect(result).to eq(winner)
      end
    end
  end

  describe '.create_user_from_oauth' do
    it 'creates user with random password' do
      user = described_class.create_user_from_oauth(
        provider: 'email',
        uid: '123',
        info: { email: 'test@example.com', first_name: 'Test', last_name: 'User' },
        tokens: {}
      )

      expect(user.persisted?).to be_truthy
      expect(user.valid?).to be_truthy
      expect(user.password).to be_present
    end

    context 'when the identity insert fails' do
      subject do
        described_class.create_user_from_oauth(
          provider: 'email',
          uid: 'dup',
          info: { email: 'test@example.com' },
          tokens: {}
        )
      end

      before do
        allow_any_instance_of(Spree.customer_class).to receive(:identities)
          .and_raise(ActiveRecord::RecordNotUnique)
      end

      it 'rolls back the user' do
        expect do
          expect { subject }.to raise_error(ActiveRecord::RecordNotUnique)
        end.not_to change(Spree.customer_class, :count)
      end
    end
  end

  describe '#expired?' do
    context 'when expires_at is nil' do
      subject { Spree::UserIdentity.new(user: spree_customers(:jane), provider: 'email', uid: 'user_12', expires_at: nil) }

      it { is_expected.not_to be_expired }
    end

    context 'when expires_at is in the future' do
      subject do
        Spree::UserIdentity.new(
          user: spree_customers(:jane),
          provider: 'email',
          uid: 'user_13',
          expires_at: 1.hour.from_now
        )
      end

      it { is_expected.not_to be_expired }
    end

    context 'when expires_at is in the past' do
      subject { Spree::UserIdentity.new(user: spree_customers(:jane), provider: 'email', uid: 'user_14', expires_at: 1.hour.ago) }

      it { is_expected.to be_expired }
    end
  end
end
