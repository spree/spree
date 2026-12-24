module Spree
  # A product feed: the store's catalog as files a shopping service reads.
  # Files are generated in the background and kept in storage, never built
  # per request (docs/plans/6.2-product-feeds.md).
  class DataFeed < Spree.base_class
    include Spree::ProviderListing

    has_prefix_id :df

    self.whitelisted_ransackable_attributes = %w[name slug type active]
    search_by :name, :slug

    # How long a change waits before the feed is regenerated, so a burst of
    # changes costs one run.
    REGENERATE_DELAY = 10.minutes
    STALE_MARKER_EXPIRY = 1.hour

    belongs_to :store, class_name: 'Spree::Store', foreign_key: 'store_id'
    # Set for a type that covers one market, see {.single_market?}.
    belongs_to :market, class_name: 'Spree::Market', optional: true, inverse_of: :data_feeds
    has_many :files, -> { order(:id) }, class_name: 'Spree::DataFeedFile', inverse_of: :data_feed, dependent: :destroy

    scope :for_store, ->(store) { where(store: store) }
    scope :active, -> { where(active: true) }

    before_validation :generate_slug
    # Before the files are destroyed, so a run lists none that would be left.
    before_destroy :lock_row, prepend: true

    with_options presence: true do
      validates :store
      validates :name, uniqueness: { scope: :store_id }
      validates :slug, uniqueness: { scope: :store_id }
    end
    # One feed of each type per store: the dashboard turns a type on or off.
    validates :type, uniqueness: { scope: :store_id }, allow_nil: true
    validate :market_belongs_to_store, if: :market
    # Only when it changes, so a feed that already has one can still be turned off.
    validates :market, absence: true, if: -> { !self.class.single_market? && will_save_change_to_market_id? }

    # Feeds with no regeneration queued.
    scope :unclaimed, -> { where(stale_at: nil).or(where(stale_at: ...(REGENERATE_DELAY + STALE_MARKER_EXPIRY).ago)) }

    after_commit :generate_later, on: %i[create update], if: :just_activated?
    # Nothing refreshes an inactive feed, so its files would be stale by the
    # time it is turned on again.
    after_commit :remove_files, on: :update, if: :just_deactivated?
    after_commit :move_files_to_market, on: :update, if: :just_moved_to_another_market?

    # Marks the store's active feeds stale and queues one regeneration for
    # each, delayed by {REGENERATE_DELAY}. A feed already stale has its run
    # queued, so it is left alone, unless the marker is older than any run
    # takes to start: then the process that set it stopped before queueing.
    #
    # @param store [Spree::Store]
    # @return [void]
    def self.mark_stale(store)
      # Whole seconds, so the job's copy matches the column on every database.
      marker = Time.current.floor
      store.data_feeds.active.unclaimed.ids.each do |id|
        next unless unclaimed.where(id: id).update_all(stale_at: marker) == 1

        enqueued = begin
          Spree::DataFeeds::GenerateJob.set(wait: REGENERATE_DELAY).perform_later(id, marker)
        rescue StandardError
          where(id: id).update_all(stale_at: nil)
          raise
        end
        # perform_later answers false when the queue refuses the job.
        where(id: id).update_all(stale_at: nil) unless enqueued
      end
    end

    # @return [ActiveJob::Base, false] false when the queue refuses the job
    def generate_later
      Spree::DataFeeds::GenerateJob.perform_later(id)
    end

    # The files a generation writes, as market and language pairs. A type
    # that does not say gets one file, for the default market in its default
    # language.
    #
    # @return [Array<Array(Spree::Market, String)>]
    def file_targets
      market = store.default_market
      market ? [[market, market.default_locale]] : []
    end

    # Builds the presenter for one file. A presenter written before 6.2
    # takes the feed alone.
    #
    # @return [Spree::DataFeeds::BasePresenter]
    def presenter_for(channel:, market:, locale:, origin:)
      presenter_class = self.class.presenter_class
      return presenter_class.new(self, channel: channel, market: market, locale: locale, origin: origin) if takes_file_context?(presenter_class)

      Spree::Deprecation.warn(
        "#{presenter_class}#initialize takes the feed alone. Accept channel:, market:, locale: and origin: as well. Removed in Spree 6.5."
      )
      presenter_class.new(self)
    end

    # @deprecated The API address of the keyless feed URL, itself deprecated.
    #   Removed in 6.5.
    def formatted_url
      Spree::Deprecation.warn(
        'Spree::DataFeed#formatted_url is deprecated and will be removed in Spree 6.5. ' \
        'Feeds are served by the storefront at /{country}/{locale}/feeds/{slug}.xml.'
      )
      "#{store.formatted_url}/api/v3/store/feeds/#{slug}.xml"
    end

    private

    # A blank slug keeps the one the feed has, whose addresses are registered
    # with a shopping service.
    def generate_slug
      self.slug = slug_was if slug.blank?
      new_slug = slug.blank? ? SecureRandom.uuid : slug.parameterize
      write_attribute(:slug, new_slug)
    end

    # A presenter written before 6.2 takes the feed alone, so it has no
    # `market:` keyword, whether it defines #initialize or inherits one.
    def takes_file_context?(presenter_class)
      presenter_class.instance_method(:initialize).parameters.any? do |type, name|
        type == :keyrest || (%i[key keyreq].include?(type) && name == :market)
      end
    end

    def just_deactivated?
      !active? && saved_change_to_active?
    end

    # Under the feed's lock, as attaching a file is, and only while the feed
    # is still off: it may have been turned on again since.
    def remove_files
      with_lock { files.destroy_all unless active? }
    end

    # Removes the other market's file at once, so its address stops serving the
    # old prices. One callback for both steps: the lock reloads the feed, after
    # which no other callback can tell that the market changed.
    def move_files_to_market
      with_lock { files.where.not(market_id: market_id).destroy_all }
      generate_later
    end

    def lock_row
      self.class.lock.where(id: id).pick(:id)
      files.reset
    end

    def just_activated?
      active? && (previously_new_record? || saved_change_to_active?)
    end

    def just_moved_to_another_market?
      active? && saved_change_to_market_id? && !just_activated?
    end

    def market_belongs_to_store
      errors.add(:market, :invalid) unless market.store_id == store_id
    end

    class << self
      def label
        raise NotImplementedError
      end

      def provider_name
        raise NotImplementedError
      end

      def presenter_class
        raise NotImplementedError
      end

      # @return [String] the feed's type on the wire
      def api_type
        self == Spree::DataFeed ? super : provider_name
      end

      # One line on what the feed is for, shown in the dashboard.
      #
      # @return [String, nil]
      def description
        nil
      end

      # @return [String, nil] the `spree.data_feeds.<api_type>.description`
      #   translation when there is one, otherwise {.description}
      def human_description
        I18n.t("spree.data_feeds.#{api_type}.description", default: description)
      end

      # @return [Boolean] whether a feed of the type covers one market, which
      #   the merchant chooses, instead of every market
      def single_market?
        false
      end

      # @return [Array<Hash>] the registered types and what the dashboard shows of them
      def types_listing
        available_types.map do |klass|
          {
            type: klass.api_type, label: klass.label, description: klass.human_description, logo_url: klass.logo_url,
            single_market: klass.single_market?
          }
        end
      end

      # @return [String] the MIME type of the feed's files
      def content_type
        'application/xml'
      end

      # @return [String] the extension of the feed's files
      def file_extension
        'xml'
      end

      def available_types
        Spree.data_feed_types
      end
    end
  end
end
