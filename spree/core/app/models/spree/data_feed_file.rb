module Spree
  # One generated file of a product feed, for one market in one language.
  # It is private: a request streams it, never links to storage
  # (docs/plans/6.2-product-feeds.md).
  class DataFeedFile < Spree.base_class
    has_prefix_id :dff

    ERROR_CODES = %w[storefront_url_missing generation_failed].freeze

    belongs_to :data_feed, class_name: 'Spree::DataFeed', inverse_of: :files
    belongs_to :market, -> { with_deleted }, class_name: 'Spree::Market', inverse_of: false

    has_one_attached :file, service: Spree.private_storage_service_name

    validates :locale, presence: true, uniqueness: { scope: [:data_feed_id, :market_id] }
    validates :error_code, inclusion: { in: ERROR_CODES }, allow_nil: true

    delegate :store, to: :data_feed

    # Writes the file for its market and language. A failure records its
    # error code and keeps the last good file, so the feed goes on serving it.
    # A blank storefront URL setting removes the file instead: its links
    # would point at an address the store gave up.
    #
    # @return [Boolean] whether a file was written
    def generate
      blob = nil
      started_at = Time.current
      origin = store.preferred_storefront_url.presence
      if origin.nil?
        file.purge_later if file.attached?
        return fail_with('storefront_url_missing')
      end

      channel = store.default_channel
      presenter = data_feed.presenter_for(channel: channel, market: market, locale: locale, origin: origin)
      body = Spree::Current.with_store(store) do
        Spree::Current.channel = channel
        Spree::Current.market = market
        Spree::Current.currency = market.currency
        Spree::Current.locale = locale
        Spree::Current.content_locale = store.default_market&.default_locale
        I18n.with_locale(locale) { presenter.call }
      end

      # Uploaded before it is attached, so a failed upload leaves the last
      # good file in place.
      io = StringIO.new(body)
      blob = ActiveStorage::Blob.build_after_unfurling(
        io: io, filename: filename, content_type: data_feed.class.content_type,
        identify: false, service_name: Spree.private_storage_service_name
      )
      blob.save!
      blob.upload_without_unfurling(io)
      # Two runs of one feed can overlap when the queue does not limit them,
      # so a rendering older than the attached one is dropped.
      superseded = false
      transaction do
        lock!
        superseded = generated_at.present? && generated_at > started_at
        unless superseded
          file.attach(blob)
          update!(generated_at: Time.current, item_count: presenter.try(:item_count).to_i, error_code: nil)
        end
      end
      blob.purge_later if superseded
      true
    rescue StandardError => e
      blob.purge_later if blob&.persisted? && !blob.attachments.exists?
      Rails.error.report(e, context: { data_feed_id: data_feed_id, market_id: market_id, locale: locale }, source: 'spree.data_feeds')
      fail_with('generation_failed')
    end

    # @return [String, nil] the country of the file's `/{country}/{locale}` address
    def country_code
      market.default_country&.iso&.downcase
    end

    # @return [String]
    def filename
      "#{data_feed.slug}-#{country_code}-#{locale}.#{data_feed.class.file_extension}"
    end

    private

    # Written alone, so a replacement left pending by a rolled-back attach is
    # never saved with it.
    def fail_with(error_code)
      update_columns(error_code: error_code, updated_at: Time.current)
      false
    end
  end
end
