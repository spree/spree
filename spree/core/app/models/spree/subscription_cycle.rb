module Spree
  # One billing period of one subscription: the unit a customer skips, the
  # billing history, and the idempotency anchor for renewals — the unique
  # index on `(subscription_id, sequence)` stops a second cycle for one period
  # (docs/plans/6.2-subscriptions.md).
  #
  # Failed charges are failed payments on the cycle's order; the cycle keeps
  # only the attempt count and when to try next.
  class SubscriptionCycle < Spree.base_class
    has_prefix_id :subcyc

    include Spree::HasStatus

    has_status :scheduled, :prepared, :processing, :retrying, :paid, :failed, :skipped, :canceled,
               default: :scheduled

    belongs_to :subscription, class_name: 'Spree::Subscription', inverse_of: :cycles
    # The signup order for cycle 1, the renewal order afterwards. A retry
    # reuses it rather than building a second order for one period.
    belongs_to :order, class_name: 'Spree::Order', optional: true, inverse_of: :subscription_cycles

    validates :sequence, numericality: { only_integer: true, greater_than: 0 },
                         uniqueness: { scope: spree_base_uniqueness_scope + [:subscription_id], if: :will_save_change_to_sequence? }
    validates :period_start, :period_end, :scheduled_at, presence: true
    validates :attempts_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

    scope :on_subscriptions_with_status, ->(*statuses) { joins(:subscription).merge(Spree::Subscription.with_status(*statuses)) }

    # Cycles of plans with `lead_days` whose draft order should be built now.
    scope :due_for_preparation, lambda { |at = Time.current|
      scheduled.on_subscriptions_with_status(:active).where(arel_table[:prepare_at].lteq(at))
    }

    # Cycles whose first charge is due.
    scope :due_for_renewal, lambda { |at = Time.current|
      with_status(:scheduled, :prepared).on_subscriptions_with_status(:active).where(arel_table[:scheduled_at].lteq(at))
    }

    # Failed charges whose next attempt is due. Only on past-due
    # subscriptions: pausing or canceling one stops its retries.
    scope :due_for_retry, lambda { |at = Time.current|
      retrying.on_subscriptions_with_status(:past_due).where(arel_table[:next_attempt_at].lteq(at))
    }
  end
end
