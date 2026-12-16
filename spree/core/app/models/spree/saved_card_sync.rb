module Spree
  # One run of "Link saved cards" on a payment method: the record the Admin
  # API returns to poll, and the report of what the run linked
  # (docs/plans/6.2-csv-import-presets-and-order-import.md, section 3).
  class SavedCardSync < Spree.base_class
    has_prefix_id :cardsync

    include Spree::SingleStoreResource
    include Spree::HasStatus

    has_status :pending, :running, :completed, :failed, default: :pending

    ACTIVE_STATUSES = %w[pending running].freeze
    # How many unmatched provider customers the report lists. The count is
    # always exact; the list is for a person to read.
    UNMATCHED_CUSTOMERS_LIMIT = 500
    # A run writes its progress after every provider customer. One silent for
    # this long has stopped, its worker gone, and no longer blocks a new run.
    STALLED_AFTER = 1.hour

    belongs_to :payment_method, -> { with_deleted }, class_name: 'Spree::PaymentMethod', inverse_of: false
    belongs_to :user, class_name: Spree.admin_user_class.to_s, optional: true

    attribute :unmatched_customers, default: -> { [] }

    validate :payment_method_links_saved_cards, on: :create
    validate :no_other_active_sync, on: :create

    before_create :fail_stalled_syncs

    scope :active, -> { where(status: ACTIVE_STATUSES) }
    scope :stalled, -> { active.where(updated_at: ...STALLED_AFTER.ago) }

    self.whitelisted_ransackable_attributes = %w[status created_at]

    # @return [Boolean]
    def active?
      status.in?(ACTIVE_STATUSES)
    end

    # Runs the sync in the background. A run the queue refuses is marked
    # failed at once, so it never blocks the next one.
    #
    # @return [Boolean] whether the job was queued
    def enqueue
      return true if Spree::PaymentMethods::LinkSavedCardsJob.perform_later(id)

      not_queued
    rescue ActiveJob::EnqueueError => e
      Rails.error.report(e, handled: true, context: { saved_card_sync_id: id }, source: 'spree.payments')
      not_queued
    end

    private

    def payment_method_links_saved_cards
      return if payment_method.nil?
      return if payment_method.supports_saved_card_linking? && payment_method.store_id == store_id

      errors.add(:payment_method, :saved_card_linking_unsupported)
    end

    # Two runs on one account would race to create the same cards.
    def no_other_active_sync
      return if payment_method.nil?
      return unless self.class.active.where(updated_at: STALLED_AFTER.ago..).exists?(payment_method_id: payment_method_id)

      errors.add(:base, :saved_card_sync_in_progress)
    end

    def not_queued
      message = I18n.t('spree.saved_card_sync_not_queued')
      update_columns(status: 'failed', error_message: message, completed_at: Time.current, updated_at: Time.current)
      errors.add(:base, message)
      false
    end

    def fail_stalled_syncs
      now = Time.current
      self.class.stalled.where(payment_method_id: payment_method_id).
        update_all(status: 'failed', error_message: I18n.t('spree.saved_card_sync_stalled'), completed_at: now, updated_at: now)
    end
  end
end
