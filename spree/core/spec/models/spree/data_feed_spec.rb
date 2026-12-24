require 'spec_helper'

describe Spree::DataFeed, type: :model do
  use_record_fixtures

  let(:store) { @default_store }

  def create_generated_file(data_feed)
    data_feed.files.create!(
      market: store.default_market, locale: 'en', generated_at: Time.current, item_count: 1,
      file: { io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false }
    )
  end

  describe 'generating on create and activation' do
    it 'generates a new active feed at once' do
      expect {
        Spree::DataFeed::Google.create!(
          name: 'test',
          active: true,
          store: store
        )
      }.to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end

    it 'does not generate a new inactive feed' do
      expect {
        Spree::DataFeed::Google.create!(
          name: 'test',
          store: store,
          active: false
        )
      }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end

    it 'generates a feed when it is activated' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', store: store, active: false)

      expect { data_feed.update!(active: true) }.to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id)
    end

    it 'removes its files when it is deactivated, so turning it on again serves nothing stale' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)
      create_generated_file(data_feed)

      data_feed.update!(active: false)

      expect(data_feed.files.reload).to be_empty
    end

    it 'keeps the files of a feed turned on again before its cleanup ran' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)
      create_generated_file(data_feed)
      data_feed.update_columns(active: true)

      data_feed.send(:remove_files)

      expect(data_feed.files.reload).not_to be_empty
    end

    it 'does not generate on a rename' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)

      expect { data_feed.update!(name: 'Renamed') }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end
  end

  describe '.mark_stale' do
    let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }
    let!(:inactive_feed) do
      stub_const('CustomDataFeed', Class.new(described_class))
      CustomDataFeed.create!(store: store, name: 'Off', active: false)
    end

    it 'marks active feeds stale and queues one regeneration ten minutes later' do
      freeze_time do
        expect { described_class.mark_stale(store) }.
          to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id, Time.current).at(10.minutes.from_now).exactly(:once)

        expect(data_feed.reload.stale_at).to eq(Time.current)
        expect(inactive_feed.reload.stale_at).to be_nil
      end
    end

    it 'adds nothing for a feed already stale' do
      described_class.mark_stale(store)

      expect { described_class.mark_stale(store) }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end

    it "leaves another store's feeds alone" do
      other_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: spree_stores(:other))

      described_class.mark_stale(store)

      expect(other_feed.reload.stale_at).to be_nil
    end

    it 'queues again for a marker whose process stopped before queueing' do
      data_feed.update_columns(stale_at: 2.hours.ago)

      expect { described_class.mark_stale(store) }.
        to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id, kind_of(Time))
    end

    it 'leaves the feed unmarked when the queue refuses the job' do
      job = instance_double(ActiveJob::ConfiguredJob, perform_later: false)
      allow(Spree::DataFeeds::GenerateJob).to receive(:set).and_return(job)

      described_class.mark_stale(store)

      expect(data_feed.reload.stale_at).to be_nil
    end
  end

  describe '#destroy' do
    it 'locks the feed before it reads the files, so one a run has just listed goes too' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)
      data_feed.files.load
      allow(data_feed.class).to receive(:lock).and_wrap_original do |original|
        Spree::DataFeedFile.create!(data_feed_id: data_feed.id, market: store.default_market, locale: 'fr')
        original.call
      end

      data_feed.destroy!

      expect(data_feed.class).to have_received(:lock)
      expect(Spree::DataFeedFile.where(data_feed_id: data_feed.id)).to be_empty
    end
  end

  describe 'type' do
    let!(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store) }

    it 'is taken once per store' do
      duplicate = Spree::DataFeed::Google.new(active: true, store: store, name: 'Google Ads')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors).to be_of_kind(:type, :taken)
      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'is free for another store and for another type' do
      stub_const('CustomDataFeed', Class.new(described_class))

      expect(Spree::DataFeed::Google.new(name: 'test', active: true, store: spree_stores(:other))).to be_valid
      expect(CustomDataFeed.new(store: store, name: 'Custom')).to be_valid
    end
  end

  describe 'slug' do
    it 'keeps its value when it is blanked, so registered addresses go on working' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: 'google-shopping')

      data_feed.update!(slug: '')

      expect(data_feed.reload.slug).to eq('google-shopping')
    end
  end

  describe '.api_type' do
    it "is the provider's name, never the class" do
      expect(described_class.api_type).to eq('data_feed')
      expect(described_class.api_type_for('Spree::DataFeed::Google')).to eq('google')
    end
  end

  describe '.types_listing' do
    it 'describes each registered type' do
      expect(described_class.types_listing).to include(
        type: 'google', label: 'Google Merchant Center', description: Spree::DataFeed::Google.description, single_market: false,
        logo_url: a_string_starting_with('data:image/svg+xml')
      )
    end
  end

  describe 'market' do
    it 'does not stop a feed of a type that covers every market from being turned off' do
      data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)
      data_feed.update_columns(market_id: store.default_market.id)

      expect(data_feed.reload.update(active: false)).to be(true)

      france = create_market(name: 'France', store: store, countries: [Spree::Country.by_iso('FR')])
      expect(data_feed.update(market: france)).to be(false)
    end

    it "must be one of the feed's store's markets" do
      data_feed = Spree::DataFeed::Google.new(
        name: 'test',
        active: true,
        store: store,
        market: create_market(countries: [Spree::Country.by_iso('FR')], name: 'Market 1', store: spree_stores(:other))
      )

      expect(data_feed).not_to be_valid
      expect(data_feed.errors[:market]).to be_present
    end

    it 'is optional' do
      expect(Spree::DataFeed::Google.new(name: 'test', active: true, store: store)).to be_valid
    end
  end

  it 'deletes its files with it' do
    data_feed = Spree::DataFeed::Google.create!(name: 'test', active: true, store: store)
    feed_file = Spree::DataFeedFile.create!(data_feed: data_feed, market: store.default_market, locale: 'en')

    feed_file.data_feed.destroy!

    expect(Spree::DataFeedFile.exists?(feed_file.id)).to be(false)
  end

  # A feed type an application registered before 6.2.
  describe 'a custom feed type' do
    let(:legacy_presenter) do
      Class.new do
        def initialize(data_feed)
          @data_feed = data_feed
        end

        def call
          "<feed>#{@data_feed.slug}</feed>"
        end
      end
    end
    let(:feed_class) do
      presenter = legacy_presenter
      Class.new(Spree::DataFeed::Google) do
        define_singleton_method(:presenter_class) { presenter }
        define_method(:file_targets) { Spree::DataFeed.instance_method(:file_targets).bind_call(self) }
      end
    end
    let(:data_feed) do
      Spree::DataFeed::Google.create!(
        name: 'test',
        active: true,
        store: store,
        slug: 'custom'
      ).becomes(feed_class)
    end

    it 'gets one file, for the default market in its default language' do
      expect(data_feed.file_targets).to eq([[store.default_market, store.default_market.default_locale]])
    end

    it 'still builds with a presenter that takes the feed alone, with a warning' do
      expect(Spree::Deprecation).to receive(:warn).with(/Removed in Spree 6.5/)

      presenter = data_feed.presenter_for(channel: store.default_channel, market: store.default_market, locale: 'en', origin: 'https://shop.example.com')

      expect(presenter.call).to eq('<feed>custom</feed>')
    end

    context 'with a presenter that subclasses BasePresenter and passes the feed up' do
      let(:legacy_presenter) do
        Class.new(Spree::DataFeeds::BasePresenter) do
          def initialize(data_feed)
            super
            @tag = 'feed'
          end

          def call
            "<#{@tag}>#{market.currency}</#{@tag}>"
          end
        end
      end

      it "builds in the store's default market" do
        allow(Spree::Deprecation).to receive(:warn)

        presenter = data_feed.presenter_for(channel: store.default_channel, market: store.default_market, locale: 'en', origin: 'https://shop.example.com')

        expect(presenter.call).to eq("<feed>#{store.default_market.currency}</feed>")
        expect(Spree::Deprecation).to have_received(:warn).with(/Removed in Spree 6.5/)
      end
    end
  end
end
