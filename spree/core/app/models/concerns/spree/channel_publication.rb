module Spree
  # A record's publication on one sales channel, with an optional window:
  # +published_at+ (null means immediately) to +unpublished_at+ (null means
  # never). Shared by product, category and collection publications so all
  # three agree on what is live on a channel. The record side is
  # Spree::ChannelPublishable.
  #
  # A publication sends `<record>.published` when it becomes live on its
  # channel and `<record>.unpublished` when it stops, whether a write or the
  # clock caused it. +announced+ remembers the last one sent: true after
  # `published`, false after `unpublished`, null on a row from before 6.1
  # that Spree::Publications::AnnounceJob has yet to read.
  module ChannelPublication
    extend ActiveSupport::Concern

    included do
      belongs_to :channel, class_name: 'Spree::Channel'

      validate :unpublished_at_after_published_at, if: -> { published_at && unpublished_at }

      scope :published, lambda {
        where('published_at IS NULL OR published_at <= ?', Time.current).
          where('unpublished_at IS NULL OR unpublished_at > ?', Time.current)
      }
      scope :not_published, -> { where('published_at > :now OR unpublished_at <= :now', now: Time.current) }

      before_create { self.announced = false }
      after_commit :announce_visibility

      delegate :store, :store_id, to: :channel

      # Channels the publications set that built this row took the record
      # off, which following the default channel must not put back. Set by
      # Spree::ChannelPublishable; never persisted.
      attr_accessor :unpublished_channel_ids
    end

    class_methods do
      # Names the record this publication puts on a channel.
      #
      # @param name [Symbol] the association, e.g. +:category+
      # @param inverse_of [Symbol] the record's publications association
      # @return [void]
      def publication_of(name, inverse_of:)
        belongs_to name, class_name: "Spree::#{name.to_s.classify}", inverse_of: inverse_of, touch: true
        alias_method :publishable, name
        define_singleton_method(:publishable_association) { name }

        validates :"#{name}_id", uniqueness: { scope: spree_base_uniqueness_scope + [:channel_id] }
        validate :channel_belongs_to_publishable_store, if: -> { publishable && channel }
      end

      # Sends the events of the given publications that became live or
      # stopped being live without a callback to send them: rows written in
      # bulk, and windows the clock opened or closed. Each batch is locked and
      # marked before its events go out, so two runs send one event.
      #
      # Rows from before 6.1 are first recorded as announcing what they show
      # now, so the first run sends nothing for them.
      #
      # @param publications [ActiveRecord::Relation] passed in rather than
      #   called on, so what a subscriber queries is not scoped to it
      # @param expired_only [Boolean] for the sweep over every publication:
      #   reads only the windows that closed, which an index answers
      # @return [void]
      def announce_changes(publications = all, expired_only: false)
        publications.where(announced: nil).in_batches do |batch|
          batch.published.update_all(announced: true)
          batch.where(announced: nil).update_all(announced: false)
        end

        announced = publications.where(announced: true)
        no_longer_live = expired_only ? announced.where(unpublished_at: ..Time.current) : announced.not_published

        { true => publications.where(announced: false).published, false => no_longer_live }.each do |live, changed|
          changed.includes(:channel, publishable_association).in_batches do |batch|
            locked = transaction { batch.lock.to_a.tap { |rows| unscoped.where(id: rows.map(&:id)).update_all(announced: live) } }
            locked.each { |publication| publication.send(:publish_visibility_event, live) }
          end
        end
      end
    end

    # @return [Boolean] whether the window is open now
    def published?
      window_open?(published_at, unpublished_at)
    end

    # Sends the event for a change in whether the publication is live, once:
    # the row is claimed in the database first, so a write and the sweep
    # cannot both send it.
    #
    # @return [void]
    def announce_visibility
      live = !destroyed? && published?
      was_live = announced.nil? ? open_before_last_save? : announced

      unless destroyed? || announced == live
        return if self.class.where(id: id, announced: announced).update_all(announced: live).zero?

        self.announced = live
        clear_attribute_changes([:announced])
      end
      publish_visibility_event(live) unless was_live == live
    end

    private

    def unpublished_at_after_published_at
      return if unpublished_at > published_at

      errors.add(:unpublished_at, :must_be_after_published_at)
    end

    def channel_belongs_to_publishable_store
      return if channel.store_id == publishable.store_id

      errors.add(:channel, :invalid)
    end

    def publish_visibility_event(live)
      return if publishable.nil?

      publishable.publish_event("#{publishable.event_prefix}.#{live ? 'published' : 'unpublished'}", nil, { channel_id: channel.prefixed_id })
    end

    def window_open?(opens_at, closes_at)
      (opens_at.nil? || opens_at <= Time.current) && (closes_at.nil? || closes_at > Time.current)
    end

    # What a row from before 6.1 showed before the write being announced.
    def open_before_last_save?
      return false if previously_new_record?

      window_open?(saved_change_to_published_at? ? published_at_before_last_save : published_at,
                   saved_change_to_unpublished_at? ? unpublished_at_before_last_save : unpublished_at)
    end
  end
end
