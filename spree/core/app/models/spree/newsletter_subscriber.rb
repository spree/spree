module Spree
  class NewsletterSubscriber < Spree.base_class
    has_prefix_id :sub

    include Spree::HasCustomFields
    include Spree::SingleStoreResource

    publishes_lifecycle_events
    publishes_event :verified
    publishes_events :subscription_requested, :unsubscribe_requested,
                     serializer: 'Spree::Api::V3::NewsletterSubscriberRequestEventSerializer'

    has_secure_token :verification_token

    generates_token_for :unsubscribe do
      email
    end

    #
    # Associations
    #
    belongs_to :customer, optional: true, class_name: Spree.customer_class&.name

    include Spree::DeprecatedCustomerAlias

    #
    # Validations
    #
    validates :email,
              presence: true,
              format: { with: URI::MailTo::EMAIL_REGEXP },
              uniqueness: { case_sensitive: false, scope: spree_base_uniqueness_scope + [:store_id] }

    #
    # Scopes
    #
    scope :verified, -> { where.not(verified_at: nil) }
    scope :unverified, -> { where(verified_at: nil) }

    #
    # Callbacks
    #
    before_validation :set_store, unless: :store_id?
    normalizes :email, with: ->(email) { email.to_s.strip.downcase.presence }

    #
    # Ransack filtering
    #
    self.whitelisted_ransackable_attributes = %w[email verified_at]
    self.whitelisted_ransackable_scopes = %w[verified unverified]
    self.ransackable_scope_types = %w[verified unverified].index_with('boolean')

    def accepts_email_marketing
      return customer.accepts_email_marketing if customer.present?

      verified?
    end

    def verified?
      verified_at.present?
    end

    def to_csv(store = nil)
      Spree::CSV::NewsletterSubscriberPresenter.new(self, store || self.store).call
    end

    def self.subscribe(email:, customer: nil, store: nil, redirect_url: nil)
      store ||= customer&.store || Spree::Current.store

      Spree::Newsletter::Subscribe.new(
        email: email,
        current_user: customer,
        current_store: store,
        redirect_url: redirect_url
      ).call
    end

    def self.verify(token:)
      subscriber = unverified.find_by!(verification_token: token)

      Spree::Newsletter::Verify.new(subscriber: subscriber).call
    end

    private

    def set_store
      self.store ||= Spree::Current.store
    end
  end
end
