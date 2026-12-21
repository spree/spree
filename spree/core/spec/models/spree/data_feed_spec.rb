require 'spec_helper'

describe Spree::DataFeed, type: :model do
  let(:store) { @default_store }

  describe 'generating on create and activation' do
    it 'generates a new active feed at once' do
      expect { create(:google_data_feed, store: store) }.to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end

    it 'does not generate a new inactive feed' do
      expect { create(:google_data_feed, store: store, active: false) }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end

    it 'generates a feed when it is activated' do
      data_feed = create(:google_data_feed, store: store, active: false)

      expect { data_feed.update!(active: true) }.to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id)
    end

    it 'does not generate on a rename' do
      data_feed = create(:google_data_feed, store: store)

      expect { data_feed.update!(name: 'Renamed') }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end
  end

  describe '.mark_stale' do
    let!(:data_feed) { create(:google_data_feed, store: store) }
    let!(:inactive_feed) { create(:google_data_feed, store: store, name: 'Off', active: false) }

    it 'marks active feeds stale and queues one regeneration ten minutes later' do
      freeze_time do
        expect { described_class.mark_stale(store) }.
          to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id).at(10.minutes.from_now).exactly(:once)

        expect(data_feed.reload.stale_at).to eq(Time.current)
        expect(inactive_feed.reload.stale_at).to be_nil
      end
    end

    it 'adds nothing for a feed already stale' do
      described_class.mark_stale(store)

      expect { described_class.mark_stale(store) }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end

    it "leaves another store's feeds alone" do
      other_feed = create(:google_data_feed, store: create(:store))

      described_class.mark_stale(store)

      expect(other_feed.reload.stale_at).to be_nil
    end
  end

  describe 'market' do
    it "must be one of the feed's store's markets" do
      data_feed = build(:google_data_feed, store: store, market: create(:market, store: create(:store)))

      expect(data_feed).not_to be_valid
      expect(data_feed.errors[:market]).to be_present
    end

    it 'is optional' do
      expect(build(:google_data_feed, store: store)).to be_valid
    end
  end

  it 'deletes its files with it' do
    feed_file = create(:data_feed_file, data_feed: create(:google_data_feed, store: store))

    feed_file.data_feed.destroy!

    expect(Spree::DataFeedFile.exists?(feed_file.id)).to be(false)
  end
end
