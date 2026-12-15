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

    belongs_to :payment_method, -> { with_deleted }, class_name: 'Spree::PaymentMethod', inverse_of: false
    belongs_to :user, class_name: Spree.admin_user_class.to_s, optional: true

    attribute :unmatched_customers, default: -> { [] }

    validate :payment_method_links_saved_cards, on: :create
    validate :no_other_active_sync, on: :create

    scope :active, -> { where(status: ACTIVE_STATUSES) }

    self.whitelisted_ransackable_attributes = %w[status created_at]

    # @return [Boolean]
    def active?
      status.in?(ACTIVE_STATUSES)
    end

    # Runs the sync in the background.
    #
    # @return [void]
    def enqueue
      Spree::PaymentMethods::LinkSavedCardsJob.perform_later(id)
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
      return unless self.class.active.exists?(payment_method_id: payment_method_id)

      errors.add(:base, :saved_card_sync_in_progress)
    end
  end
end
