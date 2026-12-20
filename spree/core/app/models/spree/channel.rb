module Spree
  # Lightweight distribution surface within a Store: online storefront, POS,
  # marketplace integration, wholesale portal. Channels carry order
  # attribution and the routing-strategy override.
  class Channel < Spree.base_class
    DEFAULT_CODE = 'online'.freeze

    has_prefix_id :ch

    include Spree::SingleStoreResource
    include Spree::Metadata
    include Spree::OrderRouting::HasStrategyPreference
    include Spree::Channel::Gating

    # Empty -> falls back to the Store-level preference.
    preference :order_routing_strategy, :string, default: nil,
                                                 parse_on_set: ->(value) { Spree::ApiTyped.class_name_for(Spree.order_routing.strategies, value) }
    exposes_preferences :order_routing_strategy
    # See #publish_on_following_channels.
    preference :follow_default_channel, :boolean, default: false
    exposes_preferences :follow_default_channel

    has_many :orders, class_name: 'Spree::Order', inverse_of: :channel, dependent: :nullify
    has_many :order_routing_rules, class_name: 'Spree::OrderRoutingRule', dependent: :destroy
    has_many :publications, class_name: 'Spree::ProductPublication', dependent: :destroy
    has_many :products, through: :publications, class_name: 'Spree::Product'
    has_many :category_publications, class_name: 'Spree::CategoryPublication', dependent: :destroy, inverse_of: :channel
    has_many :categories, through: :category_publications, class_name: 'Spree::Category'
    has_many :collection_publications, class_name: 'Spree::CollectionPublication', dependent: :destroy, inverse_of: :channel
    has_many :collections, through: :collection_publications, class_name: 'Spree::Collection'
    # When set, only the default catalog's products are visible on this
    # channel; unset means all publications.
    belongs_to :default_catalog, class_name: 'Spree::Catalog', optional: true
    has_many :api_keys, class_name: 'Spree::ApiKey', dependent: :nullify
    # The store whose Agentic channel this is, if any.
    has_one :agentic_store, class_name: 'Spree::Store', foreign_key: :agentic_channel_id, inverse_of: :agentic_channel, dependent: :nullify
    # Optional fulfillment-origin allowlist: no rows means every store
    # location serves this channel (docs/plans/6.0-channel-delivery.md).
    has_many :channel_stock_locations, class_name: 'Spree::ChannelStockLocation',
             dependent: :destroy, inverse_of: :channel
    has_many :stock_locations, through: :channel_stock_locations, class_name: 'Spree::StockLocation',
             dependent: :destroy

    attribute :active, :boolean, default: true

    # HTTP headers arrive as ASCII-8BIT; +parameterize+ raises on those.
    normalizes :code, with: ->(value) { value.to_s.dup.force_encoding(Encoding::UTF_8).parameterize.presence }

    before_validation :backfill_code_from_name, if: -> { code.blank? && name.present? }
    before_validation :promote_first_channel_to_default

    validates :name, presence: true
    validates :code, presence: true, uniqueness: { scope: spree_base_uniqueness_scope + [:store_id] }

    # Demote any prior default in the same transaction so the partial unique
    # index ("only one default per store") never sees two TRUE rows. Runs
    # before save so MySQL — which can't enforce a partial unique index — also
    # arrives at a single default without relying on DB constraints.
    before_save :demote_other_defaults, if: -> { default? && will_save_change_to_default? }
    before_destroy :ensure_not_default
    # prepend: the +dependent: :nullify+ on +api_keys+ registers its own
    # before_destroy at association-declaration time; without prepend it would
    # clear every binding before this guard could see them.
    before_destroy :ensure_no_active_bound_api_keys, prepend: true
    after_create :ensure_default_order_routing_rules

    scope :active, -> { where(active: true) }
    scope :default, -> { where(default: true) }

    self.whitelisted_ransackable_attributes = %w[name code active default store_id]
    search_by :name

    # Publishes records of one kind (products, categories or collections) on
    # every channel in the current scope
    # (`store.channels.where(id: ids).publish_records(Spree::Category, category_ids)`),
    # refreshing each record once rather than once per channel. Re-publishing
    # keeps an existing window unless a new one is given.
    # @param model_class [Class<Spree::ChannelPublishable>]
    # @param record_ids [Array<Integer>, Integer]
    # @param published_at [Time, nil] when the publications go live; nil means immediately
    # @param unpublished_at [Time, nil] when the publications come down; nil means never
    # @param publish_events [Boolean] false to tell nobody, as a backfill does
    # @return [Integer] the number of publications created or updated
    def self.publish_records(model_class, record_ids, published_at: nil, unpublished_at: nil, publish_events: true)
      record_ids = Array(record_ids).map(&:to_s).uniq
      channels = all.to_a
      return 0 if record_ids.empty? || channels.empty?

      reflection = model_class.reflect_on_association(model_class.publications_association)
      # Only a product new to the default channel is followed: a re-publish or new dates there are not copied.
      defaults = model_class <= Spree::Product ? channels.select(&:default?) : []
      # Stored to the microsecond, so the rows this call inserted are the ones created at this time.
      now = Time.current.floor(6)
      # One transaction, so the copies on following channels are written with the publications they copy.
      transaction do
        count = channels.sum do |channel|
          channel.send(:upsert_publication_rows, reflection.klass, reflection.foreign_key.to_sym, record_ids, published_at, unpublished_at, now:)
        end
        channel_ids = channels.map(&:id)
        announce_publications(reflection.klass.where(channel_id: channel_ids, reflection.foreign_key => record_ids), channel_ids, publish_events)
        # Locks are taken in one order everywhere: publications, then
        # channels, then the records, so following channels are written
        # before the records are refreshed.
        channels.each(&:touch)
        # Unscoped: this runs inside the relation's scoping, which every Channel query here would inherit.
        unscoped do
          defaults.each do |channel|
            rows = reflection.klass.where(channel_id: channel.id, product_id: record_ids, created_at: now).
                   pluck(:product_id, :published_at, :unpublished_at)
            channel.publish_on_following_channels(rows, publish_events: publish_events, refresh: false)
          end
        end
        model_class.refresh_after_publishing(record_ids)
        count
      end
    end

    # Unpublishes records of one kind from every channel in the current scope.
    # @param model_class [Class<Spree::ChannelPublishable>]
    # @param record_ids [Array<Integer>, Integer]
    # @return [Integer] the number of publications destroyed
    def self.unpublish_records(model_class, record_ids)
      record_ids = Array(record_ids).map(&:to_s).uniq
      channels = all.to_a
      return 0 if record_ids.empty? || channels.empty?

      reflection = model_class.reflect_on_association(model_class.publications_association)
      removed = reflection.klass.includes(reflection.inverse_of.name, :channel).
                where(channel_id: channels.map(&:id), reflection.foreign_key => record_ids).destroy_all
      model_class.refresh_after_publishing(record_ids)
      emptied_channel_ids = removed.map(&:channel_id).uniq
      channels.select { |channel| emptied_channel_ids.include?(channel.id) }.each(&:touch)
      removed.size
    end

    # The bulk upsert skips the publication callbacks, so a job announces the
    # rows once the caller's transaction commits: an event carries its
    # record's whole payload, too much to build per row in a request. Without
    # events they are recorded as announced: a backfill tells nobody.
    def self.announce_publications(publications, channel_ids, publish_events)
      if publish_events
        ActiveRecord.after_all_transactions_commit { Spree::Publications::AnnounceJob.perform_later(publications.klass.name, channel_ids) }
      else
        publications.published.update_all(announced: true)
        publications.not_published.update_all(announced: false)
      end
    end
    private_class_method :announce_publications

    # Publishes the given products on every channel in the current scope.
    # @param product_ids [Array<Integer>, Integer]
    # @return [Integer] the number of ProductPublications created or updated
    def self.add_products(product_ids)
      publish_records(Spree::Product, product_ids)
    end

    # Unpublishes the given products from every channel in the current scope.
    # @param product_ids [Array<Integer>, Integer]
    # @return [Integer] the number of ProductPublications destroyed
    def self.remove_products(product_ids)
      unpublish_records(Spree::Product, product_ids)
    end

    # @param product_ids [Array<String>]
    # @return [void]
    def self.refresh_products(product_ids)
      Spree::Product.refresh_after_publishing(product_ids)
    end

    # Publishes records of one kind on this channel, with an optional window.
    # @see .publish_records
    def publish_records(model_class, record_ids, published_at: nil, unpublished_at: nil, publish_events: true)
      self.class.where(id: id).publish_records(model_class, record_ids, published_at: published_at, unpublished_at: unpublished_at,
                                                                        publish_events: publish_events)
    end

    # Publishes products new to this channel, the store's default, on every
    # active channel that follows it, with the dates they were given here.
    # Leaves off a channel the open transaction took the product off.
    # Called by .publish_records and by Spree::ProductPublication once its
    # row is saved.
    # @param rows [Array<Array(Integer, Time, Time)>] product id, published_at, unpublished_at
    # @param publish_events [Boolean]
    # @param refresh [Boolean] false when the caller refreshes the products itself
    # @return [Integer] the number of publications created
    def publish_on_following_channels(rows, publish_events: true, refresh: true)
      return 0 unless default?

      followers = store.channels.active.where.not(id: id).select(&:preferred_follow_default_channel)
      created = 0
      followers.each do |follower|
        kept = rows.reject { |product_id, _, _| Spree::ProductPublication.taken_off_in_transaction?(product_id, follower.id) }
        created += follower.insert_publications(Spree::Product, kept, publish_events: publish_events, refresh: false)
      end
      created
    ensure
      # Once every follower has its rows, so the products are locked last.
      Spree::Product.refresh_after_publishing(rows.map(&:first)) if refresh && created&.positive?
    end

    # Publishes on this channel every product, category and collection the
    # source channel publishes, with the same dates and without events. Those
    # already here are left as they are.
    # @param source [Spree::Channel]
    def copy_publications_from(source)
      [Spree::Product, Spree::Category, Spree::Collection].each do |model|
        reflection = model.reflect_on_association(model.publications_association)
        reflection.klass.where(channel: source).in_batches(of: 1_000, use_ranges: true) do |batch|
          insert_publications(model, batch.pluck(reflection.foreign_key, :published_at, :unpublished_at), publish_events: false)
        end
      end
    end

    # Publishes records of one kind on this channel, each with its own dates,
    # leaving any already here as they are.
    # @param model_class [Class<Spree::ChannelPublishable>]
    # @param rows [Array<Array(Integer, Time, Time)>] record id, published_at, unpublished_at
    # @param publish_events [Boolean] false to tell nobody, as a backfill does
    # @param refresh [Boolean] false when the caller refreshes the records itself
    # @return [Integer] the number of publications created
    def insert_publications(model_class, rows, publish_events: true, refresh: true)
      return 0 if rows.empty?

      reflection = model_class.reflect_on_association(model_class.publications_association)
      foreign_key = reflection.foreign_key.to_sym
      now = Time.current.floor(6)
      records = rows.map do |record_id, published_at, unpublished_at|
        # Without events a row is written already announced, so no announcer can claim it in between.
        live = (published_at.nil? || published_at <= now) && (unpublished_at.nil? || unpublished_at > now)
        { foreign_key => record_id, channel_id: id, published_at: published_at, unpublished_at: unpublished_at,
          announced: !publish_events && live, created_at: now, updated_at: now }
      end
      # Rows already here are skipped by the unique index. MySQL rejects an
      # explicit conflict target and returns no rows; there the rows this call
      # inserted are the ones created at its time.
      record_ids = if mysql_adapter?
                     reflection.klass.insert_all(records, record_timestamps: false)
                     reflection.klass.where(channel_id: id, foreign_key => rows.map(&:first), created_at: now).pluck(foreign_key)
                   else
                     reflection.klass.insert_all(records, record_timestamps: false, unique_by: [foreign_key, :channel_id],
                                                          returning: [foreign_key]).rows.flatten
                   end
      return 0 if record_ids.empty?

      self.class.send(:announce_publications, reflection.klass.where(channel_id: id, foreign_key => record_ids), [id], true) if publish_events
      touch
      model_class.refresh_after_publishing(record_ids) if refresh
      record_ids.size
    end

    # Unpublishes records of one kind from this channel.
    # @see .unpublish_records
    def unpublish_records(model_class, record_ids)
      self.class.where(id: id).unpublish_records(model_class, record_ids)
    end

    # Publishes the given products on this channel. Optionally sets the
    # publication window; if not given, the products will be published
    # immediately with no end date.
    # @param product_ids [Array<Integer>, Integer] the IDs of the products to publish on this channel
    # @param published_at [Time, nil] when the publications go live; nil means immediately
    # @param unpublished_at [Time, nil] when the publications come down; nil means never
    # @return [Integer] the number of ProductPublications created or updated
    def add_products(product_ids, published_at: nil, unpublished_at: nil)
      publish_records(Spree::Product, product_ids, published_at: published_at, unpublished_at: unpublished_at)
    end

    # Unpublishes the given products from this channel.
    # @param product_ids [Array<Integer>, Integer] the IDs of the products to unpublish
    # @return [Integer] the number of ProductPublications destroyed
    def remove_products(product_ids)
      unpublish_records(Spree::Product, product_ids)
    end

    # @return [Boolean]
    def can_be_deleted?
      !default? && !api_keys.active.exists?
    end

    # Whether packages originating from this stock location may serve this
    # channel's carts. No linked locations means every store location.
    #
    # @param stock_location [Spree::StockLocation, nil]
    # @return [Boolean]
    def serves_location?(stock_location)
      return false if stock_location.nil?
      return true if served_stock_location_ids.empty?

      served_stock_location_ids.include?(stock_location.id)
    end

    # @return [Array<Integer>] ids of the locations this channel is limited to
    def served_stock_location_ids
      @served_stock_location_ids ||= channel_stock_locations.map(&:stock_location_id)
    end

    # The locations allowed to fulfill this channel's traffic.
    #
    # @return [ActiveRecord::Relation<Spree::StockLocation>]
    def served_stock_locations
      return store.stock_locations if served_stock_location_ids.empty?

      store.stock_locations.where(id: served_stock_location_ids)
    end

    private

    def upsert_publication_rows(publication_class, foreign_key, record_ids, published_at, unpublished_at, now:)
      # Only include window columns in the upsert payload when the caller
      # explicitly passed a value. Leaving them out keeps existing
      # publication schedules intact on re-publish — otherwise +on_duplicate:
      # :update+ + +update_only+ would rewrite scheduled +published_at+ /
      # +unpublished_at+ to NULL whenever the bulk action re-runs without
      # dates.
      base = { channel_id: id, announced: false, created_at: now, updated_at: now }
      base[:published_at] = published_at unless published_at.nil?
      base[:unpublished_at] = unpublished_at unless unpublished_at.nil?

      records_to_upsert = record_ids.map { |record_id| base.merge(foreign_key => record_id) }

      # Only update the window columns the caller passed. When neither was
      # passed, treat re-publish as a no-op (+on_duplicate: :skip+ → MySQL
      # +INSERT IGNORE+, PG/SQLite +ON CONFLICT DO NOTHING+).
      update_columns = []
      update_columns << :published_at unless published_at.nil?
      update_columns << :unpublished_at unless unpublished_at.nil?
      opts = if update_columns.empty?
               { on_duplicate: :skip }
             else
               { record_timestamps: false, update_only: update_columns, on_duplicate: :update }
             end
      # MySQL infers the conflict target from the table's unique constraints
      # and rejects an explicit +unique_by+; PostgreSQL/SQLite require it.
      opts[:unique_by] = [foreign_key, :channel_id] unless mysql_adapter?

      publication_class.upsert_all(records_to_upsert, **opts)
      records_to_upsert.size
    end

    def ensure_not_default
      return unless default?
      return if destroyed_by_association.present?

      errors.add(:base, :cannot_delete_default_channel, message: I18n.t('spree.errors.messages.cannot_delete_default_channel'))
      throw :abort
    end

    # Fail closed: deleting a channel must not silently convert its bound
    # publishable keys into unbound (store-wide) credentials via the
    # +dependent: :nullify+ above. Active keys block deletion — revoke or
    # rebind them first; revoked keys are historical and nullify freely.
    # Store-cascade deletes skip the guard (the keys die with the store).
    def ensure_no_active_bound_api_keys
      return unless api_keys.active.exists?
      return if destroyed_by_association.present?

      errors.add(:base, :cannot_delete_channel_with_active_api_keys, message: I18n.t('spree.errors.messages.cannot_delete_channel_with_active_api_keys'))
      throw :abort
    end

    def backfill_code_from_name
      self.code = name
    end

    # First channel on a store becomes the default. Lets the
    # +Stores::Channels#ensure_default_channel+ seed path and the legacy
    # admin "create channel" form both produce a sensible default without
    # the caller having to know.
    def promote_first_channel_to_default
      return if default
      return unless new_record? && store_id.present?

      self.default = true unless Spree::Channel.where(store_id: store_id).exists?
    end

    def demote_other_defaults
      Spree::Channel.where(store_id: store_id, default: true).where.not(id: id).update_all(default: false)
    end

    # Default ordering: preferred location wins, then minimize splits, then
    # fall back to StockLocation.default. See docs/plans/6.0-order-routing.md.
    def ensure_default_order_routing_rules
      return if order_routing_rules.any?

      Spree::OrderRouting::Rules::PreferredLocation.create!(store: store, channel: self, position: 1)
      Spree::OrderRouting::Rules::MinimizeSplits.create!(store: store , channel: self, position: 2)
      Spree::OrderRouting::Rules::DefaultLocation.create!(store: store, channel: self, position: 3)
    end
  end
end
