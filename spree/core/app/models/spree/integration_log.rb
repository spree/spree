module Spree
  # One call an integration made to its third-party service: what was sent,
  # what came back, and how long it took. Written through
  # {Spree::Integration#log_call}; never changed afterwards.
  class IntegrationLog < Spree.base_class
    has_prefix_id :intlog

    belongs_to :integration, class_name: 'Spree::Integration'

    validates :operation, presence: true

    scope :newest_first, -> { order(created_at: :desc, id: :desc) }

    self.whitelisted_ransackable_attributes = %w[operation status created_at]

    def readonly?
      persisted?
    end
  end
end
