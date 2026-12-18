module Spree
  class DigitalLink < Spree.base_class
    has_prefix_id :dl  # Spree-specific: digital link

    publishes_lifecycle_events
    publishes_event :downloaded

    has_secure_token on: :save

    if defined?(Spree::Security::DigitalLinks)
      include Spree::Security::DigitalLinks
    end

    belongs_to :digital_asset, class_name: 'Spree::DigitalAsset'
    belongs_to :line_item, class_name: 'Spree::LineItem'
    # The continuing grant a subscription renews (docs/plans/6.2-subscriptions.md).
    belongs_to :subscription_item, class_name: 'Spree::SubscriptionItem', optional: true, inverse_of: :digital_links

    before_validation :set_defaults, on: :create
    validates :access_counter, numericality: { greater_than_or_equal_to: 0 }

    delegate :filename, :content_type, to: :digital_asset
    # The order's store is authoritative for both the download-limit flags and,
    # passed into the asset, the limit values — so one store answers the whole
    # check. Public so the keyless download endpoint can derive store context
    # from the link (emailed links carry no publishable key).
    delegate :store, to: :line_item
    delegate :order, to: :line_item

    # @deprecated Use {#digital_asset}; removed in 6.3.
    def digital
      Spree::Deprecation.warn('Spree::DigitalLink#digital is deprecated and will be removed in Spree 6.3. Use #digital_asset instead.')
      digital_asset
    end

    # @deprecated Use {#digital_asset=}; removed in 6.3.
    def digital=(value)
      Spree::Deprecation.warn('Spree::DigitalLink#digital= is deprecated and will be removed in Spree 6.3. Use #digital_asset= instead.')
      self.digital_asset = value
    end

    def authorizable?
      !(expired? || access_limit_exceeded? || awaiting_payment?)
    end

    # Digital goods are fulfilled the moment an order is placed, payment or
    # not. The download waits while captured money, together with what a card
    # or payment provider holds, does not cover the order: an order placed with
    # its payment still to come, or paid in part by check or bank transfer that
    # has not arrived. It opens once the payment arrives. The legacy +failed+,
    # +void+ and +balance_due+ values read like their 6.0 counterparts.
    def awaiting_payment?
      return false unless order.payment_required?
      return true if order.payment_status.in?(%w[none failed void])
      return false unless order.payment_status.in?(%w[authorized partially_paid balance_due])

      # A split checkout paid once, against its group.
      payer = order.grouped? ? order.order_group : order
      # One read, so a payment completing meanwhile is counted once.
      payments = payer.payments.valid.with_status(:completed, :pending, :requested).includes(:payment_method, :source).to_a
      covered = payments.select { |payment| payment.completed? || funds_held?(payment) }

      covered.sum(&:amount) < payer.total
    end

    def expired?
      expiry = expires_at
      expiry.present? && expiry <= Time.current
    end

    def access_limit_exceeded?
      if store.preferred_limit_digital_download_count
        access_counter >= digital_asset.effective_authorized_clicks(store)
      else
        false
      end
    end

    # This method should be called when a download is initiated.
    # It returns +true+ or +false+ depending on whether the authorization is granted.
    #
    # The access-limit check and the counter increment run inside a row lock so
    # concurrent requests sharing the same token cannot each pass the cap before
    # any of them increments the counter (TOCTOU race).
    def authorize!
      ActiveRecord::Base.connected_to(role: :writing) do
        with_lock do
          authorizable? && increment!(:access_counter, touch: true)
        end
      end
    end

    def reset!
      self.access_counter = 0
      self.created_at = Time.current
      save!
    end

    # @return [Time, nil] when access lapses, or nil when day limits are off
    def expires_at
      return unless store.preferred_limit_digital_download_days

      created_at + digital_asset.effective_authorized_days(store).days
    end

    private

    # An offline method (check, bank transfer) takes neither a card nor a
    # payment session: its pending payment is a promise, not money held. Nor
    # is a provider's transfer still on its way, or a payment the provider has
    # received but not yet authorized, which it will not let be captured.
    def funds_held?(payment)
      method = payment.payment_method
      return true if method.nil?
      return false unless method.source_required? || method.session_required?

      payment.source.try(:holds_funds?) != false && method.can_capture?(payment)
    end

    def set_defaults
      self.access_counter ||= 0
    end
  end
end
