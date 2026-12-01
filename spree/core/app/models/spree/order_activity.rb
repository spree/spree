module Spree
  # One step on an order's timeline: a payment settled, a fulfillment
  # shipped, a change confirmed, a staff comment
  # (docs/plans/6.1-order-timeline.md).
  #
  # Written by {Spree::OrderActivitySubscriber} from the events the order's
  # records publish, or by a staff member commenting. Only a comment changes
  # afterwards, when its author edits it within {comment_edit_window}.
  # `details` keeps what the entry shows and could not read later — amounts,
  # numbers, a card's last digits — and never a person's name or address.
  class OrderActivity < Spree.base_class
    has_prefix_id :ordact

    include Spree::ActedBy

    COMMENT = 'comment'.freeze

    # How long after posting a comment its author may still edit it.
    class_attribute :comment_edit_window, default: 5.minutes

    belongs_to :order, class_name: 'Spree::Order', inverse_of: :activities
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

    # When its author can no longer edit this comment; nil for any other entry.
    #
    # @return [Time, nil]
    def editable_until
      created_at + comment_edit_window if comment? && created_at
    end

    private

    def only_comments_change
      if !comment?
        errors.add(:base, I18n.t('spree.order_activity_not_editable'))
      elsif body_changed? && Time.current > editable_until
        errors.add(:base, I18n.t('spree.order_activity_edit_window_passed', minutes: comment_edit_window.in_minutes.to_i))
      end
    end

    def mark_edited
      self.edited_at = Time.current
    end
  end
end
