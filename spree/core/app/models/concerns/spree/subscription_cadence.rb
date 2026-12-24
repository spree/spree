module Spree
  # How often something renews: every `interval_count` `interval_unit`s,
  # optionally prepared `lead_days` ahead. Shared by a plan and the
  # subscriptions that copy their cadence from it
  # (docs/plans/6.2-subscriptions.md).
  module SubscriptionCadence
    extend ActiveSupport::Concern

    # The shortest each unit can be, so a cycle is never prepared before the
    # one ahead of it is charged.
    MINIMUM_DAYS_PER_UNIT = { 'day' => 1, 'week' => 7, 'month' => 28, 'year' => 365 }.freeze
    INTERVAL_UNITS = MINIMUM_DAYS_PER_UNIT.keys.freeze

    included do
      validates :interval_unit, inclusion: { in: INTERVAL_UNITS }
      validates :interval_count, numericality: { only_integer: true, greater_than: 0 }
      validates :lead_days, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
      validate :lead_days_within_interval,
               if: -> { lead_days.to_i.positive? && interval_count.to_i.positive? && INTERVAL_UNITS.include?(interval_unit) }
    end

    private

    def lead_days_within_interval
      shortest_interval = MINIMUM_DAYS_PER_UNIT.fetch(interval_unit) * interval_count
      errors.add(:lead_days, :less_than, count: shortest_interval) if lead_days >= shortest_interval
    end
  end
end
