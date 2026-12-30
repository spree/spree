module Spree
  # A record merchants publish per sales channel: a product, category or
  # collection. Its publications are written as one set, a row per channel
  # (+channel_id+, optional +published_at+ / +unpublished_at+, or the +id+ of
  # an existing publication). Channels left out are unpublished. The set is
  # saved with the record, in its transaction, so a save that fails changes
  # nothing; a row naming a publication or channel the record's store does
  # not have raises ActiveRecord::RecordNotFound. The publication side is
  # Spree::ChannelPublication.
  module ChannelPublishable
    extend ActiveSupport::Concern

    included do
      class_attribute :publications_association, instance_writer: false

      # Twice so a save that skips validation still writes the set.
      before_validation :assign_pending_publications
      before_save :assign_pending_publications
      validate { errors.add(publications_association, :blank) if @publication_row_unnamed }
    end

    class_methods do
      # Makes a record publishable per channel. The model declares the
      # publications association itself, with +autosave: true+; this adds the
      # channels through it, its set writer, and the `<record>.published` and
      # `<record>.unpublished` events its publications send.
      #
      # @param name [Symbol] the publications association
      # @return [void]
      def publishable_on_channels(name)
        has_many :channels, -> { distinct }, through: name, class_name: 'Spree::Channel'

        self.publications_association = name
        publishes_events :published, :unpublished

        define_method(:"#{name}=") do |rows|
          # A saved record's set is staged and written when it saves, as rows
          # are. Rails would write it at once, and orphan the publications left out.
          rows = rows.map { |row| publication_row(row) } if persisted? && rows&.first.is_a?(Spree::Base)

          if rows.nil? || rows.first.is_a?(Spree::Base)
            super(rows)
          else
            @publication_row_unnamed = false
            @pending_publications = rows.map { |row| row.to_h.with_indifferent_access }
          end
        end
      end

      # Records published on the channel with their window open.
      #
      # @param channel [Spree::Channel, nil]
      # @return [ActiveRecord::Relation]
      def published_on(channel)
        reflection = reflect_on_association(publications_association)
        where(id: reflection.klass.published.where(channel_id: channel&.id).select(reflection.foreign_key))
      end

      # Called after records are published on or unpublished from channels
      # in bulk, which skips their callbacks.
      #
      # @param ids [Array<String>]
      # @return [void]
      def refresh_after_publishing(ids)
        where(id: ids).touch_all
      end

      # Publishes every record that has no publication on every active
      # channel of its store, without events. The upgrade step for a record
      # type that was public before it was published per channel.
      #
      # @param batch_size [Integer]
      # @return [Integer] the number of records published
      def backfill_publications(batch_size: 1_000)
        published = 0

        Spree::Store.find_each do |store|
          channels = store.channels.active
          next unless channels.exists?

          where(store_id: store.id).where.missing(publications_association).in_batches(of: batch_size) do |batch|
            ids = batch.ids
            # All or none of a batch's channels, so a rerun finds an interrupted batch unpublished.
            ApplicationRecord.transaction { channels.publish_records(self, ids, publish_events: false) }
            published += ids.size
          end
        end

        published
      end
    end

    # @return [Boolean] whether a publications set was assigned
    def publications_assigned?
      @publications_assigned == true || !@pending_publications.nil?
    end

    # The publication on the channel, or nil when the record isn't published there.
    #
    # @param channel [Spree::Channel, nil]
    # @return [Spree::ChannelPublication, nil]
    def publication_for(channel)
      return nil unless channel

      publications = public_send(publications_association)
      if read_association_in_memory?(publications_association)
        publications.find { |publication| publication.channel_id == channel.id }
      else
        publications.find_by(channel_id: channel.id)
      end
    end

    private

    # Turns the assigned rows into changes on the association, which autosave
    # validates and writes with the record. Deferred from assignment because a
    # record built through its store has no store yet while its attributes
    # are assigned.
    def assign_pending_publications
      rows = @pending_publications
      return if rows.nil?

      @pending_publications = nil
      @publications_assigned = true
      publications = public_send(publications_association)
      existing = publications.to_a
      channels_by_id = publications_store.channels.where(id: rows.filter_map { |row| decode_publication_channel_id(row[:channel_id]) }).
                       index_by { |channel| channel.id.to_s }

      kept = rows.filter_map do |row|
        publication = publication_for_row(row, existing, channels_by_id, publications)
        next if publication.nil?

        # Marked by an earlier set that never saved; this one keeps it.
        publication.reload if publication.marked_for_destruction?
        publication.assign_attributes(row.slice(:published_at, :unpublished_at))
        publication
      end

      (existing - kept).each(&:mark_for_destruction)
    end

    # A row names an existing publication by id, or a channel. The channel of
    # an existing publication cannot change.
    def publication_for_row(row, existing, channels_by_id, publications)
      if row[:id].present?
        existing.find { |publication| [publication.id.to_s, publication.prefixed_id].include?(row[:id].to_s) } ||
          raise(publication_row_not_found(publications.klass, row[:id]))
      elsif row[:channel_id].present?
        channel = channels_by_id[decode_publication_channel_id(row[:channel_id]).to_s] ||
                  raise(publication_row_not_found(Spree::Channel, row[:channel_id]))
        # Added to the list, so a second row for the channel reads the first one's.
        existing.find { |publication| publication.channel_id == channel.id } || publications.build(channel: channel).tap { |built| existing << built }
      else
        # Kept for every later validation of the record, not only this one.
        @publication_row_unnamed = true
        nil
      end
    end

    # The store whose channels the record may be published on.
    def publications_store
      store
    end

    def publication_row_not_found(model, id)
      ActiveRecord::RecordNotFound.new("Couldn't find #{model.name} with param=#{id}", model.name)
    end

    def publication_row(publication)
      dates = { published_at: publication.published_at, unpublished_at: publication.unpublished_at }
      publication.persisted? ? dates.merge(id: publication.id) : dates.merge(channel_id: publication.channel_id)
    end

    def decode_publication_channel_id(value)
      return if value.blank?

      Spree::Channel.decode_own_prefixed_id(value.to_s) || value
    end
  end
end
