module Spree
  # Gives a record a timeline: the steps taken on it and the comments staff
  # leave on it (docs/plans/6.1-order-timeline.md). {Spree::ActivitySubscriber}
  # writes an entry for each event a registered kind's builder names it the
  # subject of.
  module HasActivities
    extend ActiveSupport::Concern

    included do
      has_many :activities, class_name: 'Spree::Activity', as: :subject, inverse_of: :subject, dependent: :destroy
    end

    # Whether steps taken on this record are recorded yet. A record whose
    # timeline starts later, as an order's does once it is placed, overrides it.
    #
    # @return [Boolean]
    def records_activity?
      true
    end
  end
end
