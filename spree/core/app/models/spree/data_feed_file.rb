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
    # Two runs of one feed can overlap when the queue does not limit them.
    # +generated_at+ holds when the attached rendering started, so a
    # rendering that started earlier never replaces it, and a run that
    # removes the file or fails after a newer one leaves that one alone.
    #
    # @return [Boolean] whether a file was written
    def generate
      blob = nil
      started_at = Time.current
      origin = store.preferred_storefront_url.presence
      if origin.nil?
        removed_blob = nil
        with_lock do
          next if superseded_at?(started_at)

          removed_blob = file.blob
          file.detach
          update_columns(generated_at: started_at, item_count: 0)
        end
        # Queued after the commit: a purge that runs while the attachment still
        # exists gives up and leaves the blob in storage.
        removed_blob&.purge_later
        return fail_with('storefront_url_missing', started_at)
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
      attached = attach_generated(blob, started_at: started_at, item_count: presenter.try(:item_count).to_i)
      blob.purge_later unless attached
      attached
    rescue StandardError => e
      blob.purge_later if blob&.persisted? && !blob.attachments.exists?
      Rails.error.report(e, context: { data_feed_id: data_feed_id, market_id: market_id, locale: locale }, source: 'spree.data_feeds')
      fail_with('generation_failed', started_at)
    end

    # @return [String, nil] the country of the file's `/{country}/{locale}` address
    def country_code
      market.default_country&.iso&.downcase
    end

    # The address a shopping service fetches the file from: the storefront's
    # route for it, never the stored file.
    #
    # @return [String, nil] nil while the store's storefront URL setting is blank
    def storefront_url
      origin = store.preferred_storefront_url.presence
      return if origin.nil? || country_code.nil?

      "#{origin}/#{country_code}/#{locale}/feeds/#{data_feed.slug}.#{data_feed.class.file_extension}"
    end

    # +generated_at+ alone also orders runs, so it is set when a run removes
    # the file.
    #
    # @return [Time, nil] when the file served now was generated, nil without one
    def served_file_generated_at
      generated_at if file.attached?
    end

    # @return [String]
    def filename
      "#{data_feed.slug}-#{country_code}-#{locale}.#{data_feed.class.file_extension}"
    end

    private

    # Under the feed's lock, as the cleanup after a change is, so no file is
    # attached once the feed is turned off or moved to another market.
    #
    # @return [Boolean] false when the file is no longer wanted
    def attach_generated(blob, started_at:, item_count:)
      transaction do
        data_feed.lock!
        lock!
        next false if !data_feed.active? || superseded_at?(started_at)

        file.attach(blob)
        update!(generated_at: started_at, item_count: item_count, error_code: nil)
      end
    rescue ActiveRecord::RecordNotFound
      false # Deleted while it was being written, which is no failure.
    end

    def superseded_at?(started_at)
      generated_at.present? && generated_at > started_at
    end

    # Written alone, so a replacement left pending by a rolled-back attach is
    # never saved with it, and skipped when a rendering that started later
    # has already written its file.
    def fail_with(error_code, started_at)
      self.class.where(id: id).
        where(generated_at: nil).or(self.class.where(id: id, generated_at: ..started_at)).
        update_all(error_code: error_code, updated_at: Time.current)
      false
    end
  end
end
