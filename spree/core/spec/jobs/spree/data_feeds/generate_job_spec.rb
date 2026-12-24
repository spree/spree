require 'spec_helper'

describe Spree::DataFeeds::GenerateJob, type: :job do
  let(:store) { @default_store }
  let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }
  let(:default_market) { store.default_market }
  let!(:europe) do
    create_market(
      store: store,
      name: 'Europe',
      currency: 'EUR',
      countries: [Spree::Country.by_iso('DE')],
      default_locale: 'de',
      supported_locales: %w[de fr]
    )
  end

  before { store.update!(preferred_storefront_url: 'https://shop.example.com') }

  def files
    data_feed.files.reload.map { |feed_file| [feed_file.market_id, feed_file.locale] }
  end

  it 'runs on the data feeds queue' do
    expect(described_class.new.queue_name).to eq(Spree.queues.data_feeds.to_s)
  end

  it 'leaves the translation fallbacks as they were' do
    fallbacks = Mobility.store_based_fallbacks

    described_class.perform_now(data_feed.id)

    expect(Mobility.store_based_fallbacks).to equal(fallbacks)
  end

  it 'leaves the translation fallbacks as they were when the run fails' do
    fallbacks = Mobility.store_based_fallbacks
    during_run = nil
    allow_any_instance_of(Spree::DataFeed::Google).to receive(:file_targets) do
      during_run = Mobility.store_based_fallbacks
      raise 'boom'
    end

    expect { described_class.new.perform(data_feed.id) }.to raise_error('boom')

    expect(during_run).not_to equal(fallbacks)
    expect(Mobility.store_based_fallbacks).to equal(fallbacks)
  end

  it 'writes a file for every market and every language it supports' do
    described_class.perform_now(data_feed.id)

    expect(files).to contain_exactly(
      *default_market.supported_locales_list.map { |locale| [default_market.id, locale] },
      [europe.id, 'de'], [europe.id, 'fr']
    )
    expect(data_feed.files).to all(satisfy { |feed_file| feed_file.file.attached? })
  end

  it 'lists every file before it writes the first' do
    listed = []
    allow_any_instance_of(Spree::DataFeedFile).to receive(:generate) { listed << data_feed.files.reload.size }

    described_class.perform_now(data_feed.id)

    expect(listed.first).to eq(data_feed.file_targets.size)
  end

  {
    'turned off' => ->(data_feed) { data_feed.update!(active: false) },
    'deleted' => ->(data_feed) { data_feed.destroy! }
  }.each do |state, change|
    it "lists no file for a feed #{state} once the run has started" do
      allow_any_instance_of(Spree::DataFeed::Google).to receive(:file_targets).and_wrap_original do |original|
        original.call.tap { change.call(Spree::DataFeed.find(data_feed.id)) }
      end

      described_class.perform_now(data_feed.id)

      expect(Spree::DataFeedFile.where(data_feed_id: data_feed.id)).to be_empty
    end
  end

  it 'writes the files left when the feed is turned off and on again during the run' do
    toggled = false
    allow_any_instance_of(Spree::DataFeedFile).to receive(:generate).and_wrap_original do |original|
      original.call.tap do
        next if toggled

        toggled = true
        feed = Spree::DataFeed.find(data_feed.id)
        feed.update!(active: false)
        feed.update!(active: true)
      end
    end

    described_class.perform_now(data_feed.id)

    left = data_feed.file_targets.drop(1).map { |market, locale| [market.id, locale] }
    written = data_feed.files.reload.select { |file| file.file.attached? }
    expect(left).not_to be_empty
    expect(written.map { |file| [file.market_id, file.locale] }).to match_array(left)
  end

  it 'clears stale_at' do
    data_feed.update_columns(stale_at: Time.current)

    described_class.perform_now(data_feed.id)

    expect(data_feed.reload.stale_at).to be_nil
  end

  it 'leaves one waiting run when another run starts between two changes' do
    data_feed
    clear_enqueued_jobs
    waiting = -> { enqueued_jobs.select { |job| job['job_class'] == described_class.name } }
    generations = 0
    allow_any_instance_of(Spree::DataFeedFile).to receive(:generate) { generations += 1 }

    freeze_time
    Spree::DataFeed.mark_stale(store)
    travel 5.minutes
    described_class.perform_now(data_feed.id)
    Spree::DataFeed.mark_stale(store)
    expect(waiting.call.size).to eq(2)
    generations = 0

    travel 5.minutes
    perform_enqueued_jobs(only: described_class, at: Time.current)

    expect(generations).to eq(0)
    expect(data_feed.reload.stale_at).to eq(5.minutes.ago)
    expect(waiting.call.size).to eq(1)

    travel 5.minutes
    perform_enqueued_jobs(only: described_class, at: Time.current)

    expect(generations).to eq(data_feed.file_targets.size)
    expect(data_feed.reload.stale_at).to be_nil
  end

  it 'does nothing for an inactive feed' do
    data_feed.update_columns(active: false)

    described_class.perform_now(data_feed.id)

    expect(files).to be_empty
  end

  it 'does nothing for a deleted feed' do
    expect { described_class.perform_now(0) }.not_to raise_error
  end

  context 'when one file fails' do
    before do
      allow_any_instance_of(Spree::DataFeeds::GooglePresenter).to receive(:call).and_wrap_original do |original|
        raise StandardError, 'boom' if original.receiver.market == europe && original.receiver.locale == 'fr'

        original.call
      end
    end

    it 'records its error and still writes the others' do
      described_class.perform_now(data_feed.id)

      failed = data_feed.files.find_by!(market: europe, locale: 'fr')
      expect(failed.error_code).to eq('generation_failed')
      expect(failed.file).not_to be_attached
      expect(data_feed.files.find_by!(market: europe, locale: 'de').file).to be_attached
    end

    it 'keeps the last good version of the failed file' do
      previous = data_feed.files.create!(
        market: europe,
        locale: 'fr',
        generated_at: Time.current,
        item_count: 1,
        file: { io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false }
      )
      blob = previous.file.blob

      described_class.perform_now(data_feed.id)

      expect(previous.reload.file.blob).to eq(blob)
      expect(previous.error_code).to eq('generation_failed')
    end
  end

  describe 'cleanup' do
    it 'deletes the files of a market no longer sold in' do
      described_class.perform_now(data_feed.id)
      europe.destroy!

      described_class.perform_now(data_feed.id)

      expect(files.map(&:first)).not_to include(europe.id)
    end

    it 'deletes the file of a language the market no longer supports' do
      described_class.perform_now(data_feed.id)
      europe.update!(supported_locales: %w[de])

      described_class.perform_now(data_feed.id)

      expect(files).not_to include([europe.id, 'fr'])
      expect(files).to include([europe.id, 'de'])
    end

    it 'keeps the file of a language restored while the run was writing' do
      described_class.perform_now(data_feed.id)
      europe.update!(supported_locales: %w[de])
      allow_any_instance_of(Spree::DataFeedFile).to receive(:generate).and_wrap_original do |original|
        europe.update!(supported_locales: %w[de fr])
        original.call
      end

      described_class.perform_now(data_feed.id)

      expect(files).to include([europe.id, 'fr'])
    end
  end

  # Solid Queue adds limits_concurrency when it loads, which the test
  # application does not, so the declaration is read by loading the job again.
  describe 'concurrency' do
    after { described_class.singleton_class.send(:remove_method, :limits_concurrency) }

    it 'runs one generation per feed at a time' do
      declared = nil
      described_class.define_singleton_method(:limits_concurrency) { |**options| declared = options }

      silence_warnings { load Spree::Core::Engine.root.join('app/jobs/spree/data_feeds/generate_job.rb').to_s }

      expect(declared).to include(to: 1, group: 'spree_data_feeds')
      expect(declared[:key].call(data_feed.id)).to eq(data_feed.id)
    end
  end
end
