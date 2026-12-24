require 'spec_helper'

describe Spree::DataFeedFile, type: :model do
  use_record_fixtures

  let(:store) { spree_stores(:other) }
  let(:data_feed) { Spree::DataFeed::Google.create!(name: 'test', active: true, store: store, slug: 'google') }
  let(:market) { store.default_market }
  let(:feed_file) { described_class.create!(data_feed: data_feed, market: market, locale: market.default_locale) }

  before { store.update!(preferred_storefront_url: 'https://shop.example.com') }

  def create_generated_file
    described_class.create!(
      data_feed: data_feed, market: market, locale: market.default_locale, generated_at: Time.current, item_count: 1,
      file: { io: StringIO.new('<rss version="2.0"></rss>'), filename: 'feed.xml', content_type: 'application/xml', identify: false }
    )
  end

  it 'is unique per feed, market and language' do
    duplicate = described_class.new(data_feed: data_feed, market: market, locale: feed_file.locale)

    expect(duplicate).not_to be_valid
  end

  it 'is stored on the private storage service' do
    expect(described_class.reflect_on_attachment(:file).options[:service_name]).to eq(Spree.private_storage_service_name)
  end

  describe '#storefront_url' do
    it "is the storefront's address for the market and language" do
      expect(feed_file.storefront_url).
        to eq("https://shop.example.com/#{market.default_country.iso.downcase}/#{market.default_locale}/feeds/google.xml")
    end

    it 'is nil while the storefront URL setting is blank' do
      store.update!(preferred_storefront_url: nil)

      expect(feed_file.storefront_url).to be_nil
    end
  end

  describe '#generate' do
    it 'writes the file and records when and how many items' do
      freeze_time do
        expect(feed_file.generate).to be(true)

        expect(feed_file.file).to be_attached
        expect(feed_file.file.download).to include('<rss')
        expect(feed_file.file.content_type).to eq('application/xml')
        expect(feed_file.file.filename.to_s).to eq("google-#{market.default_country.iso.downcase}-#{market.default_locale}.xml")
        expect(feed_file.generated_at).to eq(Time.current)
        expect(feed_file.error_code).to be_nil
      end
    end

    context 'in a market other than the default' do
      let(:market) do
        Spree::Market.create!(
          store: store,
          name: 'Europe',
          currency: 'EUR',
          countries: [Spree::Country.by_iso('DE')],
          default_locale: 'de',
          supported_locales: %w[de fr]
        )
      end
      let(:feed_file) { described_class.create!(data_feed: data_feed, market: market, locale: 'fr') }

      it 'builds the file in its market and language, and leaves Spree::Current as it was' do
        presenter = instance_double(Spree::DataFeeds::GooglePresenter, item_count: 0)
        allow(Spree::DataFeeds::GooglePresenter).to receive(:new).
          with(data_feed, channel: store.default_channel, market: market, locale: 'fr', origin: 'https://shop.example.com').
          and_return(presenter)
        allow(presenter).to receive(:call) do
          expect([Spree::Current.market, Spree::Current.currency, Spree::Current.locale, I18n.locale.to_s]).to eq([market, 'EUR', 'fr', 'fr'])
          '<rss/>'
        end

        expect { feed_file.generate }.not_to(change { [Spree::Current.market, Spree::Current.currency, Spree::Current.locale] })
        expect(feed_file.filename).to eq('google-de-fr.xml')
      end
    end

    context 'when the storefront URL setting is blank' do
      before { store.update!(preferred_storefront_url: nil) }

      it 'writes no file and records storefront_url_missing' do
        expect(feed_file.generate).to be(false)

        expect(feed_file.file).not_to be_attached
        expect(feed_file.reload.error_code).to eq('storefront_url_missing')
      end

      it 'removes a file written before, whose links point at the old address' do
        generated = create_generated_file

        expect { generated.generate }.to have_enqueued_job(ActiveStorage::PurgeJob).once

        expect(generated.reload.file).not_to be_attached
        expect(generated).to have_attributes(item_count: 0, served_file_generated_at: nil)
      end
    end

    context 'when a run that started later attaches its file first' do
      let(:feed_file) { create_generated_file }

      it 'keeps the newer file' do
        newer_blob = feed_file.file.blob
        allow_any_instance_of(Spree::DataFeeds::GooglePresenter).to receive(:call).and_wrap_original do |original|
          described_class.where(id: feed_file.id).update_all(generated_at: 1.minute.from_now)
          original.call
        end

        expect { expect(feed_file.generate).to be(false) }.to have_enqueued_job(ActiveStorage::PurgeJob)

        expect(feed_file.reload.file.blob).to eq(newer_blob)
      end

      it 'replaces a file whose rendering started earlier, even if it finished later' do
        older_blob = feed_file.file.blob
        allow_any_instance_of(Spree::DataFeeds::GooglePresenter).to receive(:call).and_wrap_original do |original|
          described_class.where(id: feed_file.id).update_all(generated_at: 1.minute.ago)
          original.call
        end

        expect(feed_file.generate).to be(true)

        expect(feed_file.reload.file.blob).not_to eq(older_blob)
      end

      it 'records no failure over the newer file' do
        allow_any_instance_of(Spree::DataFeeds::GooglePresenter).to receive(:call) do
          described_class.where(id: feed_file.id).update_all(generated_at: 1.minute.from_now)
          raise StandardError, 'boom'
        end

        feed_file.generate

        expect(feed_file.reload.error_code).to be_nil
      end
    end

    context 'when the feed is turned off while the file renders' do
      it 'attaches nothing' do
        allow_any_instance_of(Spree::DataFeeds::GooglePresenter).to receive(:call).and_wrap_original do |original|
          Spree::DataFeed.where(id: data_feed.id).update_all(active: false)
          original.call
        end

        expect(feed_file.generate).to be(false)

        expect(feed_file.reload.file).not_to be_attached
      end
    end

    context 'when uploading the file fails' do
      let(:feed_file) { create_generated_file }

      before do
        feed_file
        allow_any_instance_of(ActiveStorage::Blob).to receive(:upload_without_unfurling).and_raise(StandardError, 'storage down')
      end

      it 'keeps the last good file and purges the failed one' do
        blob = feed_file.file.blob

        expect { expect(feed_file.generate).to be(false) }.to have_enqueued_job(ActiveStorage::PurgeJob)

        expect(feed_file.reload.error_code).to eq('generation_failed')
        expect(feed_file.file.blob).to eq(blob)
      end
    end

    context 'when saving the new file fails' do
      let(:feed_file) { create_generated_file }

      it 'keeps the last good file and purges the new one' do
        blob = feed_file.file.blob
        allow(feed_file).to receive(:update!).and_call_original
        allow(feed_file).to receive(:update!).with(hash_including(:generated_at)).and_raise(ActiveRecord::RecordInvalid)

        expect { expect(feed_file.generate).to be(false) }.to have_enqueued_job(ActiveStorage::PurgeJob)

        expect(feed_file.reload.file.blob).to eq(blob)
      end
    end

    context 'when building the file fails' do
      let(:feed_file) { create_generated_file }

      before { allow_any_instance_of(Spree::DataFeeds::GooglePresenter).to receive(:call).and_raise(StandardError, 'boom') }

      it 'records the error and keeps the last good file' do
        blob = feed_file.file.blob

        expect(Rails.error).to receive(:report).with(instance_of(StandardError), hash_including(source: 'spree.data_feeds'))
        expect(feed_file.generate).to be(false)

        expect(feed_file.reload.error_code).to eq('generation_failed')
        expect(feed_file.file.blob).to eq(blob)
      end
    end

    it 'clears the last error once a file is written' do
      feed_file.update!(error_code: 'generation_failed')

      feed_file.generate

      expect(feed_file.reload.error_code).to be_nil
    end
  end
end
