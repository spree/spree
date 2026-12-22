require 'spec_helper'

describe Spree::DataFeeds::RegenerateAllJob, type: :job do
  let(:store) { @default_store }
  let!(:data_feed) { create(:google_data_feed, store: store) }
  let!(:other_store_feed) { create(:google_data_feed, store: create(:store)) }
  let!(:inactive_feed) { create(:google_data_feed, store: store, name: 'Off', active: false) }

  it 'runs on the data feeds queue' do
    expect(described_class.new.queue_name).to eq(Spree.queues.data_feeds.to_s)
  end

  it 'queues a generation of every active feed' do
    expect { described_class.perform_now }.
      to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id).
      and have_enqueued_job(Spree::DataFeeds::GenerateJob).with(other_store_feed.id)
  end

  it 'skips an inactive feed' do
    expect { described_class.perform_now }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(inactive_feed.id)
  end

  it 'is scheduled every four hours' do
    entry = Spree::RecurringJobs.list.find { |job| job[:class] == described_class.name }

    expect(entry).to include(cron: '37 */4 * * *')
  end
end
