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
    #
    # @return [Boolean] whether a file was written
    def generate
      blob = nil
      attached = false
      origin = store.preferred_storefront_url.presence
      return fail_with('storefront_url_missing') if origin.nil?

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
      transaction do
        file.attach(blob)
        update!(generated_at: Time.current, item_count: presenter.try(:item_count).to_i, error_code: nil)
      end
      attached = true
    rescue StandardError => e
      blob.purge_later if blob&.persisted? && !attached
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

    def fail_with(error_code)
      update!(error_code: error_code)
      false
    end
  end
end
