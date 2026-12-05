module Spree
  class DigitalLink < Spree.base_class
    has_prefix_id :dl  # Spree-specific: digital link

    publishes_lifecycle_events
    publishes_events :downloaded, :revoked, :restored

    has_secure_token on: :save

    if defined?(Spree::Security::DigitalLinks)
      include Spree::Security::DigitalLinks
    end

    belongs_to :digital_asset, class_name: 'Spree::DigitalAsset'
    belongs_to :line_item, class_name: 'Spree::LineItem'

    before_validation :set_defaults, on: :create
    validates :access_counter, numericality: { greater_than_or_equal_to: 0 }

    scope :not_revoked, -> { where(revoked_at: nil) }

    delegate :filename, :content_type, to: :digital_asset
    # The order's store is authoritative for both the download-limit flags and,
    # passed into the asset, the limit values — so one store answers the whole
    # check. Public so the keyless download endpoint can derive store context
    # from the link (emailed links carry no publishable key).
    delegate :store, to: :line_item
    delegate :order, to: :line_item

    # @deprecated Use {#digital_asset}; removed in 6.3.
    def digital
      Spree::Deprecation.warn('Spree::DigitalLink#digital is deprecated and will be removed in Spree 6.3. Use #digital_asset instead.')
      digital_asset
    end

    # @deprecated Use {#digital_asset=}; removed in 6.3.
    def digital=(value)
      Spree::Deprecation.warn('Spree::DigitalLink#digital= is deprecated and will be removed in Spree 6.3. Use #digital_asset= instead.')
      self.digital_asset = value
    end

    def authorizable?
      !(revoked? || expired? || access_limit_exceeded?)
    end

    def revoked?
      revoked_at.present?
    end

    def expired?
      expiry = expires_at
      expiry.present? && expiry <= Time.current
    end

    def access_limit_exceeded?
      if store.preferred_limit_digital_download_count
        access_counter >= digital_asset.effective_authorized_clicks(store)
      else
        false
      end
    end

    # This method should be called when a download is initiated.
    # It returns +true+ or +false+ depending on whether the authorization is granted.
    #
    # The access-limit check and the counter increment run inside a row lock so
    # concurrent requests sharing the same token cannot each pass the cap before
    # any of them increments the counter (TOCTOU race).
    def authorize!
      ActiveRecord::Base.connected_to(role: :writing) do
        with_lock do
          authorizable? && increment!(:access_counter, touch: true)
        end
      end
    end

    # Upgrade step `backfill_digital_link_expiry`; removed with the fallback in 6.3.
    #
    # @return [Integer] how many links were given an expiry
    def self.backfill_expires_at(batch_size: 1_000)
      store_ids = Spree::Store.all.select(&:preferred_limit_digital_download_days).map(&:id)
      return 0 if store_ids.empty?

      line_item_ids = Spree::LineItem.joins(:order).where(Spree::Order.table_name => { store_id: store_ids }).select(:id)

      where(expires_at: nil, line_item_id: line_item_ids).includes(:digital_asset, line_item: { order: :store }).
        find_in_batches(batch_size: batch_size).sum do |links|
          transaction do
            links.count do |link|
              expiry = link.expiry_from(link.created_at)
              expiry && where(id: link.id, expires_at: nil).update_all(expires_at: expiry) == 1
            end
          end
        end
    end

    # Revokes every link in the relation that is not revoked yet, in one
    # statement, so access goes for all of them or for none. The events follow
    # once the outermost transaction commits, so a revoke that rolls back is
    # never announced; a failure to announce one is reported and does not
    # restore it.
    #
    # @return [Array<Integer>] the ids of the links this call revoked
    def self.revoke_all!
      ids = transaction do
        not_revoked.lock.pluck(:id).tap do |locked|
          where(id: locked).update_all(revoked_at: Time.current, updated_at: Time.current) if locked.any?
        end
      end

      ActiveRecord.after_all_transactions_commit { publish_revoked(ids) } if ids.any?
      ids
    end

    # @param ids [Array<Integer>]
    def self.publish_revoked(ids)
      unscoped.where(id: ids).includes(digital_asset: { attachment_attachment: :blob }, line_item: { order: :store }).
        find_each do |link|
          link.publish_event('digital_link.revoked')
        rescue StandardError => e
          Rails.error.report(e, context: { digital_link_id: link.id }, source: 'spree.digital_link.revoke_all')
        end
    end
    private_class_method :publish_revoked

    # Gives the download allowance back and restarts the day limit from now.
    # It never shortens an expiry (a subscription link keeps its period end)
    # and never clears a revoke: restoring access is its own decision. With
    # no day limit to restart, a future expiry stays and a past one is
    # cleared, so the customer can download again.
    def reset!
      with_lock do
        fresh = expiry_from(Time.current)
        current = expires_at
        self.access_counter = 0
        self.expires_at = if fresh
                            [current, fresh].compact.max
                          elsif current&.future?
                            current
                          end
        save!
      end
    end

    # Takes access away: the link refuses every download until restored.
    # A link already revoked keeps its original time and publishes nothing.
    #
    # @return [Boolean] whether this call revoked it
    def revoke!
      change_revocation(to: Time.current, event: 'digital_link.revoked')
    end

    # Undoes a revoke. Downloads and expiry are left as they were.
    #
    # @return [Boolean] whether this call restored it
    def restore!
      change_revocation(to: nil, event: 'digital_link.restored')
    end

    # Set when the link is created, from the asset's day limit or the store's.
    #
    # A link created before the column existed has none until the upgrade
    # step `backfill_digital_link_expiry` stores it, and keeps the rule it was
    # sold under meanwhile. That fallback is removed in Spree 6.3; after it an
    # empty column means the link never expires.
    #
    # @return [Time, nil] when access lapses, or nil when it never does
    def expires_at
      super || (created_at && expiry_from(created_at))
    end

    # @param from [Time]
    # @return [Time, nil] the expiry a link issued at +from+ gets under the
    #   current settings, or nil when the store does not limit days
    def expiry_from(from)
      return unless store.preferred_limit_digital_download_days

      from + digital_asset.effective_authorized_days(store).days
    end

    private

    # Under the row lock, so a revoke and a restore racing each other (a
    # refund landing as a merchant clicks Restore) settle on one answer and
    # publish one event. Written by column: the explicit event describes the
    # change, and a lifecycle `digital_link.updated` beside it would announce
    # it twice.
    def change_revocation(to:, event:)
      # Locked by query rather than `with_lock`, which reloads the record and
      # drops the associations the event payload reads.
      changed = self.class.transaction do
        current = self.class.where(id: id).lock.pick(:revoked_at)
        if current.present? == to.present?
          # Someone else got there first: show their answer, not ours.
          self.revoked_at = current
          clear_attribute_changes([:revoked_at])
          next false
        end

        update_columns(revoked_at: to, updated_at: Time.current)
      end
      publish_event(event) if changed
      changed
    end

    def set_defaults
      self.access_counter ||= 0
      self[:expires_at] ||= expiry_from(Time.current) if line_item && digital_asset
    end
  end
end
