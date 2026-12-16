module Spree
  # One step on a record's timeline: on an order, a payment settled, a
  # fulfillment shipped, a change confirmed, a staff comment
  # (docs/plans/6.1-order-timeline.md). The record is its `subject`; a model
  # gets a timeline by including {Spree::HasActivities}.
  #
  # Written by {Spree::ActivitySubscriber} from the events the subject's
  # records publish, or by a staff member commenting. Only a comment changes
  # afterwards, when its author edits it within {comment_edit_window}.
  # `details` keeps what the entry shows and could not read later — amounts,
  # numbers, a card's last digits — and never a person's name or address.
  class Activity < Spree.base_class
    has_prefix_id :act

    include Spree::ActedBy

    COMMENT = 'comment'.freeze

    # What identifies a payment or a refund, as opposed to its amount, which
    # the order shows anyone who can read it.
    PAYMENT_DETAILS = %w[payment_id payment_method brand last4].freeze
    REFUND_DETAILS = %w[refund_id reason].freeze
    REFUND_KINDS = %w[payment.refunded refund.requested refund.failed].freeze

    # How long after posting a comment its author may still edit it.
    class_attribute :comment_edit_window, default: 5.minutes

    belongs_to :subject, polymorphic: true, inverse_of: :activities
    belongs_to :order_change, class_name: 'Spree::OrderChange', optional: true
    acted_by :actor

    validates :kind, :category, presence: true
    validates :body, presence: true, length: { maximum: 5_000 }, if: :comment?
    validate :only_comments_change, on: :update

    before_update :mark_edited, if: :body_changed?

    scope :comments, -> { where(kind: COMMENT, category: 'comments') }

    self.whitelisted_ransackable_attributes = %w[kind category created_at]

    # @return [Boolean]
    def comment?
      kind == COMMENT
    end

    # Every other entry records something that happened.
    def can_be_deleted?
      comment?
    end

    # The subject's prefixed id, read without loading the subject.
    #
    # @return [String, nil]
    def subject_prefixed_id
      association(:subject).klass&.prefixed_id_for(subject_id)
    end

    # The details a caller sees: without what identifies a payment or a refund
    # when they may not read those records. A refund entry's `transaction_id`
    # is the refund's own reference; on any other entry it is the payment's.
    #
    # @param payment_records [Boolean] whether the caller may read payments
    # @param refund_records [Boolean] whether the caller may read refunds
    # @return [Hash, nil]
    def details_for(payment_records:, refund_records:)
      return details if details.blank?

      hidden = []
      hidden += PAYMENT_DETAILS unless payment_records
      hidden += REFUND_DETAILS unless refund_records
      hidden << 'transaction_id' unless REFUND_KINDS.include?(kind) ? refund_records : payment_records
      details.except(*hidden)
    end

    # When its author can no longer edit this comment; nil for any other entry.
    #
    # @return [Time, nil]
    def editable_until
      created_at + comment_edit_window if comment? && created_at
    end

    private

    def only_comments_change
      if !comment?
        errors.add(:base, I18n.t('spree.activity_not_editable'))
      elsif body_changed? && Time.current > editable_until
        errors.add(:base, I18n.t('spree.activity_edit_window_passed', minutes: comment_edit_window.in_minutes.to_i))
      end
    end

    def mark_edited
      self.edited_at = Time.current
    end
  end
end
