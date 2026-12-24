require 'spec_helper'

describe Spree::DataFeed::OpenAi, type: :model do
  let(:store) { create(:store, preferred_storefront_url: 'https://shop.example.com') }
  let(:default_market) { store.default_market }
  let!(:europe) do
    create(:market, store: store, name: 'Europe', currency: 'EUR', countries: [Spree::Country.by_iso('DE')],
                    default_locale: 'de', supported_locales: %w[de fr])
  end

  describe 'market' do
    it 'is the one that sells to the United States when none is given' do
      default_market.update!(country_codes: ['CA'])
      united_states = create(:market, store: store, name: 'American', currency: 'USD', countries: [Spree::Country.by_iso('US')])

      expect(create(:open_ai_data_feed, store: store).market).to eq(united_states)
    end

    it 'is the default market when none sells to the United States' do
      default_market.update!(country_codes: ['CA'])

      expect(create(:open_ai_data_feed, store: store).market).to eq(default_market)
    end

    it 'keeps the one given' do
      expect(create(:open_ai_data_feed, store: store, market: europe).market).to eq(europe)
    end

    it 'stays empty once it is deleted, until the merchant picks another' do
      data_feed = create(:open_ai_data_feed, store: store, market: europe)
      europe.destroy!
      data_feed.reload.update!(active: false)

      expect(data_feed.reload.market).to be_nil
      expect(data_feed.update(market: default_market)).to be(true)
      expect(data_feed.update(market: nil)).to be(false)
    end

    it 'must be a market of the store' do
      data_feed = build(:open_ai_data_feed, store: store, market: create(:store).default_market)

      expect(data_feed).not_to be_valid
      expect(data_feed.errors).to be_of_kind(:market, :invalid)
    end

    it 'generates the feed at once when it changes' do
      data_feed = create(:open_ai_data_feed, store: store)

      expect { data_feed.update!(market: europe) }.to have_enqueued_job(Spree::DataFeeds::GenerateJob).with(data_feed.id)
    end

    it 'removes the file of the market it leaves with the change' do
      data_feed = create(:open_ai_data_feed, store: store)
      create(:data_feed_file, :generated, data_feed: data_feed, market: data_feed.market)

      described_class.transaction do
        data_feed.update!(market: europe)
        expect(data_feed.files.reload).to be_empty
      end
    end

    it 'is not brought back by a run that started before it changed' do
      data_feed = create(:open_ai_data_feed, store: store)
      moved = false
      allow_any_instance_of(described_class).to receive(:file_targets).and_wrap_original do |original|
        original.call.tap do
          next if moved

          moved = true
          described_class.find(data_feed.id).update!(market: europe)
        end
      end

      Spree::DataFeeds::GenerateJob.perform_now(data_feed.id)

      expect(data_feed.files.reload.map(&:market)).not_to include(default_market)
    end

    it 'drops the file being written for the market it leaves, without reporting an error' do
      data_feed = create(:open_ai_data_feed, store: store)
      moved = false
      allow_any_instance_of(Spree::DataFeeds::OpenAiPresenter).to receive(:call).and_wrap_original do |original|
        unless moved
          moved = true
          described_class.find(data_feed.id).update!(market: europe)
        end
        original.call
      end
      expect(Rails.error).not_to receive(:report)

      Spree::DataFeeds::GenerateJob.perform_now(data_feed.id)

      expect(moved).to be(true)
      expect(data_feed.files.reload.map(&:market)).not_to include(default_market)
    end

    it "keeps the new market's file when an earlier run finishes after it" do
      data_feed = create(:open_ai_data_feed, store: store)
      allow_any_instance_of(Spree::DataFeedFile).to receive(:generate) do
        described_class.find(data_feed.id).update!(market: europe)
        create(:data_feed_file, :generated, data_feed: data_feed, market: europe, locale: 'de')
      end

      Spree::DataFeeds::GenerateJob.perform_now(data_feed.id)

      expect(data_feed.files.reload.map(&:market)).to eq([europe])
    end

    it 'does not generate a feed that is turned off when it changes' do
      data_feed = create(:open_ai_data_feed, store: store, active: false)

      expect { data_feed.update!(market: europe) }.not_to have_enqueued_job(Spree::DataFeeds::GenerateJob)
    end
  end

  describe '#file_targets' do
    let(:data_feed) { create(:open_ai_data_feed, store: store, market: europe) }

    it 'is one file, for the market in its default language' do
      expect(data_feed.file_targets).to eq([[europe, 'de']])
    end

    it 'is empty once the market is deleted, so its file is removed' do
      create(:data_feed_file, data_feed: data_feed, market: europe, locale: 'de')
      europe.destroy!

      expect(data_feed.reload.file_targets).to eq([])
      Spree::DataFeeds::GenerateJob.perform_now(data_feed.id)
      expect(data_feed.files.reload).to be_empty
    end
  end

  it 'writes a JSON Lines file at an address that says so' do
    data_feed = create(:open_ai_data_feed, store: store, market: europe, slug: 'openai')
    Spree::DataFeeds::GenerateJob.perform_now(data_feed.id)
    file = data_feed.files.reload.sole

    expect(file.error_code).to be_nil
    expect(file.file.content_type).to eq('application/jsonl')
    expect(file.storefront_url).to eq('https://shop.example.com/de/de/feeds/openai.jsonl')
  end
end
