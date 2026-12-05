module Spree
  # A customer's standing order: which items, on what cadence, paid with which
  # saved source and shipped where (docs/plans/6.2-subscriptions.md).
  #
  # Everything a renewal needs is pinned here — cadence, addresses, delivery
  # method and payment source — and never read from the plan, the customer's
  # default card or their last order at renewal time. Every status change is a
  # workflow in `app/workflows/spree/subscriptions/`.
  class Subscription < Spree.base_class
    has_prefix_id :subscr

    # Before `has_spree_number` — see the note on Spree::StockTransfer.
    include Spree::SingleStoreResource
    include Spree::NumberIdentifier
    include Spree::HasStatus
    include Spree::SubscriptionCadence
    include Spree::Metadata

    has_spree_number prefix: 'SUB'

    has_status :active, :paused, :past_due, :canceled, default: :active

    belongs_to :store, class_name: 'Spree::Store', inverse_of: :subscriptions
    belongs_to :customer, class_name: "::#{Spree.customer_class}", inverse_of: :subscriptions
    belongs_to :subscription_plan, -> { with_deleted }, class_name: 'Spree::SubscriptionPlan', inverse_of: :subscriptions
    belongs_to :channel, class_name: 'Spree::Channel', optional: true
    belongs_to :market, -> { with_deleted }, class_name: 'Spree::Market', optional: true, inverse_of: false
    belongs_to :payment_method, -> { with_deleted }, class_name: 'Spree::PaymentMethod', optional: true, inverse_of: false
    belongs_to :payment_source, polymorphic: true, optional: true
    belongs_to :ship_address, class_name: 'Spree::Address', optional: true
    belongs_to :bill_address, class_name: 'Spree::Address', optional: true
    belongs_to :delivery_method, -> { with_deleted }, class_name: 'Spree::DeliveryMethod', optional: true, inverse_of: false
    belongs_to :origin_order, class_name: 'Spree::Order', optional: true, inverse_of: :originated_subscriptions

    # A billed cycle is billing history: it records which renewal produced
    # which order. A store cascade is the only way to remove one.
    before_destroy :ensure_no_billed_cycles, prepend: true

    has_many :items, class_name: 'Spree::SubscriptionItem', inverse_of: :subscription, dependent: :destroy
    has_many :cycles, -> { order(:sequence) }, class_name: 'Spree::SubscriptionCycle',
                                               inverse_of: :subscription, dependent: :delete_all
    # The signup order and every renewal. Orders are the financial record and
    # outlive the subscription.
    has_many :orders, class_name: 'Spree::Order', inverse_of: :subscription, dependent: :nullify

    validates :currency, presence: true
    validate :currency_matches_items, if: -> { persisted? && will_save_change_to_currency? }
    validate :subscription_plan_belongs_to_store, if: -> { will_save_change_to_subscription_plan_id? || will_save_change_to_store_id? }
    validate :payment_source_belongs_to_customer, if: :payment_details_changing?
    validate :addresses_are_snapshots, if: -> { will_save_change_to_ship_address_id? || will_save_change_to_bill_address_id? }

    private

    def ensure_no_billed_cycles
      return if destroyed_by_association.present?
      return unless cycles.where.not(order_id: nil).exists?

      errors.add(:base, :cannot_destroy_with_billed_cycles)
      throw :abort
    end

    # Item prices are locked in the currency they were set in; changing it
    # is a repricing, never a silent relabel.
    def currency_matches_items
      errors.add(:currency, :invalid) if items.where.not(currency: currency).exists?
    end

    def subscription_plan_belongs_to_store
      return if subscription_plan.nil? || subscription_plan.store_id == store_id

      errors.add(:subscription_plan, :invalid)
    end

    def payment_details_changing?
      will_save_change_to_payment_source_id? || will_save_change_to_payment_source_type? ||
        will_save_change_to_customer_id? || will_save_change_to_payment_method_id?
    end

    # A saved card or other reusable source of this customer, for this
    # subscription's payment method. A reference that loads nothing — a
    # deleted card, a missing row — is refused too.
    def payment_source_belongs_to_customer
      return if payment_source_id.nil? && payment_source_type.nil?
      return if payment_source.is_a?(Spree::PaymentSourceConcern) &&
                payment_source.customer_id == customer_id &&
                payment_source.payment_method_id == payment_method_id

      errors.add(:payment_source, :invalid)
    end

    # Ownerless copies, like an order's (Spree::Purchase::Addresses#owns_address?),
    # so editing or deleting an address book entry never moves or breaks a
    # renewal.
    def addresses_are_snapshots
      { ship_address: ship_address, bill_address: bill_address }.each do |attribute, address|
        errors.add(attribute, :invalid) if address&.owner_id.present?
      end
    end
  end
end
