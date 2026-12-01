module Spree
  # One call an integration made to its third-party service: what was sent,
  # what came back, and how long it took. Written through
  # {Spree::Integration#log_call}; never changed afterwards.
  class IntegrationLog < Spree.base_class
    has_prefix_id :intlog

    belongs_to :integration, class_name: 'Spree::Integration'

    validates :operation, presence: true

    scope :newest_first, -> { order(created_at: :desc, id: :desc) }
    # A call the service refused, by status or by an error in its answer, or
    # one nothing answered. Two-state (see Spree::Base.ransack_flag): the
    # false side is the calls answered below 400 with no error.
    scope :failed, lambda { |*values|
      case Spree::Base.ransack_flag(*values)
      when true then where(status: nil).or(where(status: 400..)).or(where.not(error: nil))
      when false then where(status: ...400, error: nil)
      else all
      end
    }

    self.whitelisted_ransackable_attributes = %w[operation status created_at]
    self.whitelisted_ransackable_scopes = %w[failed]
    self.ransackable_scope_types = { 'failed' => 'boolean' }

    def self.ransackable_scopes_skip_sanitize_args
      %i[failed]
    end

    def readonly?
      persisted?
    end
  end
end
