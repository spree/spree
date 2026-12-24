require 'spec_helper'

RSpec.describe Spree::Policy, type: :model do
  use_record_fixtures

  let(:store) { Spree::Store.default }
  let(:policy) { Spree::Policy.create!(name: 'My Policy', owner: store) }

  describe 'Validations' do
    context 'slug uniqueness' do
      before { policy }

      it 'allows same slug for different stores' do
        other_store = spree_stores(:other)
        other_policy = Spree::Policy.create!(name: 'My Policy', owner: other_store, slug: policy.slug)
        expect(other_policy.slug).to eq(policy.slug)
      end
    end
  end

  describe 'friendly_id' do
    it 'generates friendly URLs from slug' do
      policy = Spree::Policy.create!(owner: @default_store, name: 'My Policy', slug: 'my-policy')
      expect(policy.to_param).to eq('my-policy')
    end

    it 'maintains slug history' do
      policy = Spree::Policy.create!(owner: @default_store, name: 'My Policy 4')
      old_slug = policy.slug
      policy.update(slug: 'new-slug')

      expect(policy.to_param).to eq('new-slug')
      expect(described_class.where(owner: policy.owner).friendly.find(old_slug)).to eq(policy)
    end

    it 'finds an old slug from any locale, since the slug is not translated' do
      policy = Spree::Policy.create!(owner: @default_store, name: 'Return Policy')
      Mobility.with_locale(:fr) { policy.update!(name: 'Retours', slug: 'returns') }
      policy.update!(slug: 'refunds')

      expect(Mobility.with_locale(:en) { described_class.find_from_permalink_history!('returns') }).to eq(policy)
    end

    context 'when the policy is destroyed' do
      it 'fully destroys the slug' do
        policy = Spree::Policy.create!(owner: @default_store, name: 'Test policy 123', slug: 'test-policy-123')
        expect(policy.slugs.count).to eq(1)

        policy.destroy

        expect(FriendlyId::Slug.with_deleted.find_by(slug: 'test-policy-123')).to be_blank
      end
    end
  end

  describe 'Translations' do
    it 'supports translations for name' do
      policy = Spree::Policy.create!(owner: @default_store, name: 'Privacy Policy')

      I18n.with_locale(:es) do
        policy.name = 'Política de Privacidad'
        policy.body = 'Política de Privacidad'
        policy.save!
      end

      expect(policy.name).to eq('Privacy Policy')
      I18n.with_locale(:es) do
        expect(policy.name).to eq('Política de Privacidad')
        expect(policy.body).to eq('Política de Privacidad')
      end
    end

    context 'when always_use_translations is enabled' do
      before do
        @original_setting = Spree::Config.always_use_translations
        Spree::Config.always_use_translations = true
      end

      after do
        Spree::Config.always_use_translations = @original_setting
      end

      it 'allows creating policies with translations' do
        I18n.with_locale(:es) do
          policy = Spree::Policy.create!(owner: store, name: 'Política de Privacidad')

          expect(policy).to be_persisted
          expect(policy.name).to eq('Política de Privacidad')
        end
      end
    end
  end

  describe 'Scopes' do
    # These read the body column directly since 6.0 — they used to join the
    # Action Text association, so the rewrite needs its own coverage.
    describe '.with_body / .without_body' do
      let!(:with_body) { Spree::Policy.create!(name: 'My Policy 9', owner: store, body: '<p>Terms</p>') }
      let!(:blank_body) { Spree::Policy.create!(name: 'My Policy 10', owner: store, body: '') }
      let!(:nil_body) { Spree::Policy.create!(name: 'My Policy 11', owner: store, body: nil) }

      # Scoped to these ids — the seeded store ships policies of its own.
      let(:ids) { [with_body.id, blank_body.id, nil_body.id] }

      it 'partitions policies on whether the body holds content' do
        expect(described_class.where(id: ids).with_body).to contain_exactly(with_body)
        expect(described_class.where(id: ids).without_body).to contain_exactly(blank_body, nil_body)
      end
    end

    describe '.for_store' do
      let(:other_store) { spree_stores(:other) }
      let!(:store1_policy) { Spree::Policy.create!(name: 'My Policy 12', owner: store) }
      let!(:store2_policy) { Spree::Policy.create!(name: 'My Policy 13', owner: other_store) }

      it 'returns policies for specific store' do
        result = described_class.for_store(store)
        expect(result).to include(store1_policy)
        expect(result).not_to include(store2_policy)
      end

      # A policy is reachable only through its owner. Anything else is a
      # cross-tenant leak: a seller's policy would otherwise surface on every
      # store's public policies endpoint.
      it 'excludes policies owned by anything other than the store' do
        seller_policy = Spree::Policy.create!(name: 'My Policy 14', owner: spree_sellers(:newcomer))

        expect(described_class.for_store(store)).not_to include(seller_policy)
      end
    end

    describe '.with_matching_name' do
      let!(:privacy_policy) { Spree::Policy.create!(name: 'Privacy Policy', owner: store) }
      let!(:terms_policy) { Spree::Policy.create!(name: 'Terms of Service', owner: store) }

      it 'finds policy by exact name match (case insensitive)' do
        expect(described_class.with_matching_name('Privacy Policy')).to include(privacy_policy)
        expect(described_class.with_matching_name('privacy policy')).to include(privacy_policy)
        expect(described_class.with_matching_name('PRIVACY POLICY')).to include(privacy_policy)
      end

      it 'does not find policy with partial match' do
        expect(described_class.with_matching_name('Privacy')).not_to include(privacy_policy)
      end

      it 'strips whitespace from search term' do
        expect(described_class.with_matching_name('  Privacy Policy  ')).to include(privacy_policy)
      end

      it 'returns empty when no match found' do
        expect(described_class.with_matching_name('Non Existent Policy')).to be_empty
      end
    end
  end
end
