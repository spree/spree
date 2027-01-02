require 'spec_helper'

describe Spree::DataFeeds::RegenerateAllJob, type: :job do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }
  let!(:other_store_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: spree_stores(:other)) }
  let!(:inactive_feed) do
    third_store = Spree::Store.create!(name: 'Third Store', code: 'third', url: 'third.example.com', mail_from_address: 'no-reply@third.example.com')
    Spree::DataFeed::Google.create!(name: 'Off', active: false, store: third_store)
  end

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
