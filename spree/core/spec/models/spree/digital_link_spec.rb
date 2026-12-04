require 'spec_helper'

describe Spree::DigitalLink, type: :model do
  let(:store) { @default_store }
  let(:digital_asset) { create(:digital_asset) }
  let(:variant) { digital_asset.variant }

  it_behaves_like 'lifecycle events'

  # The shared default store is never saved in a spec; the links read these
  # preferences from it, so they are stubbed instead.
  def store_limits(limit_days: true, days: 7, limit_count: true)
    allow_any_instance_of(Spree::Store).to receive(:preferred_limit_digital_download_days).and_return(limit_days)
    allow_any_instance_of(Spree::Store).to receive(:preferred_digital_asset_authorized_days).and_return(days)
    allow_any_instance_of(Spree::Store).to receive(:preferred_limit_digital_download_count).and_return(limit_count)
  end

  describe '#store' do
    let(:order) { create(:order, store: store) }
    let(:line_item) { create(:line_item, order: order, variant: variant) }
    let(:digital_link) { create(:digital_link, digital_asset: digital_asset, line_item: line_item) }

    # The keyless download endpoint derives store context from the link, so
    # this must be callable from outside the model — a private method would
    # raise NoMethodError there.
    it 'is public' do
      expect(digital_link.public_methods).to include(:store)
    end

    it 'returns the owning order store' do
      expect(digital_link.store).to eq(order.store)
    end
  end

  describe '#expires_at' do
    before { store_limits }

    it 'is stored when the link is created, from the store day limit' do
      freeze_time do
        link = create(:digital_link)

        expect(link.read_attribute(:expires_at)).to eq(7.days.from_now)
      end
    end

    it 'takes the asset override over the store setting' do
      freeze_time do
        link = create(:digital_link, digital_asset: create(:digital_asset, authorized_days: 30))

        expect(link.expires_at).to eq(30.days.from_now)
      end
    end

    it 'keeps an expiry given at creation' do
      expiry = 1.year.from_now.change(usec: 0)

      expect(create(:digital_link, expires_at: expiry).expires_at).to eq(expiry)
    end

    it 'is empty when the store does not limit days' do
      store_limits(limit_days: false)

      expect(create(:digital_link).expires_at).to be_nil
    end

    it 'does not move when the store setting changes' do
      link = create(:digital_link)

      expect { store_limits(days: 1) }.not_to(change { link.reload.expires_at })
    end

    context 'when the link predates the stored expiry' do
      let(:link) { create(:digital_link) }

      before { link.update_columns(expires_at: nil, created_at: 2.days.ago.change(usec: 0)) }

      it 'falls back to the day limit counted from when it was issued' do
        expect(link.reload.expires_at).to eq(link.created_at + 7.days)
      end

      it 'has none while the store does not limit days' do
        store_limits(limit_days: false)

        expect(link.reload.expires_at).to be_nil
      end
    end
  end

  describe '.backfill_expires_at' do
    let!(:legacy) { create(:digital_link) }
    let!(:current) { create(:digital_link) }

    before do
      store_limits
      legacy.update_columns(expires_at: nil, created_at: 10.days.ago.change(usec: 0))
    end

    it 'stores the expiry each legacy link computes today' do
      expect { described_class.backfill_expires_at }.to change { legacy.reload.read_attribute(:expires_at) }.from(nil).to(legacy.created_at + 7.days)
    end

    it 'leaves links that already have one alone and reports what it stored' do
      expect { expect(described_class.backfill_expires_at).to eq(1) }.not_to(change { current.reload.expires_at })
    end

    it 'keeps an expired legacy link expired' do
      described_class.backfill_expires_at

      expect(legacy.reload).to be_expired
    end

    it 'leaves links of stores that do not limit days empty' do
      store_limits(limit_days: false)

      expect(described_class.backfill_expires_at).to eq(0)
      expect(legacy.reload.read_attribute(:expires_at)).to be_nil
    end
  end

  describe '#reset!' do
    let!(:digital_link) { create(:digital_link, access_counter: 5) }

    it 'resets access_counter' do
      expect { digital_link.reset! }.to change(digital_link, :access_counter).from(5).to(0)
    end

    it 'restarts the day limit from now' do
      digital_link.update_column(:expires_at, 1.day.ago)

      freeze_time do
        digital_link.reset!

        expect(digital_link.reload.expires_at).to eq(digital_link.digital_asset.effective_authorized_days(store).days.from_now)
        expect(digital_link).not_to be_expired
      end
    end

    it 'never shortens an expiry' do
      later = 1.year.from_now.change(usec: 0)
      digital_link.update_column(:expires_at, later)

      digital_link.reset!

      expect(digital_link.reload.expires_at).to eq(later)
    end

    it 'keeps a future expiry and clears a past one when the store has no day limit' do
      store_limits(limit_days: false)
      later = 1.month.from_now.change(usec: 0)
      digital_link.update_column(:expires_at, later)
      digital_link.reset!
      expect(digital_link.reload.expires_at).to eq(later)

      digital_link.update_column(:expires_at, 1.day.ago)
      digital_link.reset!
      expect(digital_link.reload.expires_at).to be_nil
    end

    it 'does not clear a revoke' do
      digital_link.revoke!

      digital_link.reset!

      expect(digital_link.reload).to be_revoked
    end
  end

  describe '#revoke!' do
    let!(:digital_link) { create(:digital_link) }

    it 'refuses downloads from then on' do
      expect { digital_link.revoke! }.to change(digital_link, :authorizable?).from(true).to(false)
      expect(digital_link.reload).to be_revoked
      expect(digital_link.authorize!).to be_falsey
    end

    it 'publishes no lifecycle update beside it' do
      allow(digital_link).to receive(:publish_event).and_call_original
      expect(digital_link).not_to receive(:publish_event).with('digital_link.updated', any_args)

      digital_link.revoke!
    end

    it 'shows the stored state when another caller revoked it first' do
      Spree::DigitalLink.where(id: digital_link.id).update_all(revoked_at: Time.current)

      expect(digital_link.revoke!).to be(false)
      expect(digital_link).to be_revoked
    end

    it 'publishes digital_link.revoked once' do
      allow(digital_link).to receive(:publish_event).and_call_original
      expect(digital_link).to receive(:publish_event).with('digital_link.revoked').once

      expect(digital_link.revoke!).to be(true)
      expect(digital_link.revoke!).to be(false)
    end
  end

  describe '.revoke_all!' do
    let!(:open_links) { create_list(:digital_link, 2) }
    let!(:revoked) { create(:digital_link).tap(&:revoke!) }

    it 'revokes the open links, publishes one event each and returns their ids' do
      published = []
      allow_any_instance_of(described_class).to receive(:publish_event) { |link, name| published << [link.id, name] }

      ids = described_class.where(id: open_links.map(&:id) + [revoked.id]).revoke_all!

      expect(ids).to match_array(open_links.map(&:id))
      expect(open_links.map(&:reload)).to all(be_revoked)
      expect(published).to match_array(open_links.map { |link| [link.id, 'digital_link.revoked'] })
    end

    it 'keeps them revoked when an event fails to publish' do
      allow_any_instance_of(described_class).to receive(:publish_event).and_raise(StandardError, 'boom')

      described_class.where(id: open_links.map(&:id)).revoke_all!

      expect(open_links.map(&:reload)).to all(be_revoked)
    end
  end

  describe '#restore!' do
    let!(:digital_link) { create(:digital_link) }

    before { digital_link.revoke! }

    it 'gives access back once, publishing digital_link.restored' do
      allow(digital_link).to receive(:publish_event).and_call_original
      expect(digital_link).to receive(:publish_event).with('digital_link.restored').once

      expect(digital_link.restore!).to be(true)
      expect(digital_link.restore!).to be(false)
      expect(digital_link.reload).to be_authorizable
    end
  end

  describe '#expired?' do
    context 'out of date' do
      let(:digital_link) { create(:digital_link) }

      before { digital_link.update_column(:expires_at, 1.minute.ago) }

      it { expect(digital_link.expired?).to be true }
    end

    context 'without an expiry' do
      let(:digital_link) { create(:digital_link, expires_at: nil) }

      before do
        store_limits(limit_days: false)
        digital_link.update_column(:expires_at, nil)
      end

      it { expect(digital_link.reload.expired?).to be false }
    end

    context 'still in date' do
      let(:digital_link) { create(:digital_link) }

      it { expect(digital_link.expired?).to be false }
    end
  end

  describe '#access_limit_exceeded?' do
    context 'count exceeded' do
      let(:digital_link) { create(:digital_link) }

      before do
        digital_link.update(access_counter: 1000)
        digital_link.save!
        digital_link.reload
      end

      it { expect(digital_link.access_limit_exceeded?).to be true }
    end

    context 'count exceeded but the store does not limit digital download count' do
      let(:digital_link) { create(:digital_link) }

      before { store_limits(limit_count: false) }

      it { expect(digital_link.access_limit_exceeded?).to be false }
    end

    context 'still in count range' do
      let(:digital_link) { create(:digital_link) }

      it { expect(digital_link.access_limit_exceeded?).to be false }
    end
  end

  describe '#authorizable?' do
    context 'count exceeded' do
      let(:digital_link) { create(:digital_link) }

      before do
        digital_link.update(access_counter: 1000)
        digital_link.save!
        digital_link.reload
      end

      it { expect(digital_link.authorizable?).to be false }
    end

    context 'out of date' do
      let(:digital_link) { create(:digital_link) }

      before { digital_link.update_column(:expires_at, 1.minute.ago) }

      it { expect(digital_link.authorizable?).to be false }
    end

    context 'still in date' do
      let(:digital_link) { create(:digital_link) }

      it { expect(digital_link.authorizable?).to be true }
    end
  end

  describe 'authorize!' do
    let!(:digital_link) { create(:digital_link, access_counter: 2) }
    let!(:digital_link_expired) { create(:digital_link, access_counter: 100) }

    it 'increments the access counter' do
      expect { digital_link.authorize! }.to change(digital_link, :access_counter).from(2).to(3)
    end

    it 'touches the digital_link when autorized' do
      travel 1.day do
        expect do
          digital_link.authorize!
          digital_link.reload
        end.to change { digital_link.updated_at.to_s }
      end
    end

    it 'does not touch the digital_link if not authorized' do
      travel 1.day do
        expect do
          digital_link_expired.authorize!
          digital_link_expired.reload
        end.not_to change { digital_link_expired.updated_at.to_s }
      end
    end

    context 'when the access limit is reached' do
      let(:limit) { store.preferred_digital_asset_authorized_clicks }
      let!(:digital_link) { create(:digital_link, access_counter: limit - 1) }

      it 'allows exactly the configured number of downloads and denies the rest' do
        expect(digital_link.authorize!).to be_truthy
        expect(digital_link.reload.access_counter).to eq(limit)

        expect(digital_link.authorize!).to be_falsey
        expect(digital_link.reload.access_counter).to eq(limit)
      end
    end

    # Proves the check-and-increment is atomic: two concurrent authorize! calls
    # sharing the same token cannot both pass the cap. Requires a database with
    # real concurrent connections and row-level locking (PostgreSQL).
    context 'under concurrent access', if: ENV['DB'] == 'postgres' do
      let(:limit) { store.preferred_digital_asset_authorized_clicks }
      let!(:digital_link) { create(:digital_link, access_counter: limit - 1) }

      it 'never lets the counter exceed the limit' do
        results = Array.new(5) do
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              Spree::DigitalLink.find(digital_link.id).authorize!
            end
          end
        end.map(&:value)

        expect(results.count { |granted| granted }).to eq(1)
        expect(digital_link.reload.access_counter).to eq(limit)
      end
    end
  end
end
