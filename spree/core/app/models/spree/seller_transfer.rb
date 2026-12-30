# frozen_string_literal: true

module Spree
  # What one seller earned on one order, credited when the goods went out.
  #
  # The first of the ledger's two levels. A seller earns on **fulfillment**,
  # not on payment: the marketplace holds the money until the goods actually
  # ship, and a digital order fulfils immediately so it earns immediately. The
  # second level — {Spree::SellerPayout} — sweeps these into a bank settlement
  # on the seller's own schedule.
  #
  # The amount is the seller's sale less what the marketplace charged them, and
  # is deliberately **payment-source-agnostic**: store credit and gift cards are
  # how the customer paid, which is the platform's funding concern, not the
  # seller's. They are owed their cut either way.
  #
  # A refund writes a second row against the same order rather than editing
  # this one, so what a seller has earned is always the sum of their transfers
  # and the history stays readable.
  class SellerTransfer < Spree.base_class
    has_prefix_id :vtr

    include Spree::Metadata
    # Denormalized from the seller, which never changes store — so the copy
    # cannot drift, and tenancy is structural rather than a subquery every
    # consumer must remember. Always set explicitly from the seller: ledger
    # rows are written by jobs and subscribers, where the request-scoped
    # default store is absent or wrong.
    include Spree::SingleStoreResource

    KINDS = %w[earning refund_reversal].freeze

    #
    # Associations
    #
    belongs_to :seller, class_name: 'Spree::Seller'
    belongs_to :order, class_name: 'Spree::Order'
    # Nil until a sweep settles this transfer; the stamp is what claims it, so
    # a re-run sweep can never batch the same earning twice.
    belongs_to :payout, class_name: 'Spree::SellerPayout', optional: true, inverse_of: :transfers
    belongs_to :reversed_from, class_name: 'Spree::SellerTransfer', optional: true, inverse_of: :reversals
    # What caused a reversal. Nil on an earning, and the reversal's natural
    # key: one clawback per refund, enforced by a unique index.
    belongs_to :refund, class_name: 'Spree::Refund', optional: true
    # The same for a refund given as store credit, which writes no refund row.
    belongs_to :store_credit, class_name: 'Spree::StoreCredit', optional: true
    has_many :reversals, class_name: 'Spree::SellerTransfer', foreign_key: :reversed_from_id,
                         inverse_of: :reversed_from, dependent: :nullify

    #
    # Validations
    #
    validates :amount, numericality: true
    validates :currency, presence: true
    validates :kind, presence: true, inclusion: { in: KINDS }
    validates :provider, presence: true
    validates :settled_amount, numericality: true
    validates :settled_currency, presence: true

    # A row settles in the currency it was sold in until a provider says
    # otherwise — which is the truth outright for the built-in provider, since
    # it converts nothing and moves no money. One that does convert overwrites
    # both when it reports what actually arrived.
    #
    # Written rather than worked out on read, so every query that groups or
    # sums by settlement is a plain one against a column.
    before_validation :assume_settled_as_sold, on: :create

    #
    # Statuses. No state machine: a transfer moves through the payout
    # workflows, which can explain a refusal, rather than through a transition
    # graph (docs/plans/6.0-service-workflows.md).
    #
    include Spree::HasStatus
    # `processing` is an attempt that failed and will be tried again;
    # `unresolved` is one whose outcome the provider could not report, which
    # nothing may retry until a person establishes what happened.
    has_status :pending, :processing, :completed, :failed, :unresolved, default: :pending

    #
    # Scopes
    #
    scope :earnings, -> { where(kind: 'earning') }
    scope :reversals_only, -> { where(kind: 'refund_reversal') }
    # Safe to ask the provider about again: never sent, or refused outright.
    # Deliberately excludes `unresolved`, where the provider could not say
    # whether the money moved — asking again is how it moves twice.
    scope :retryable, -> { with_status('pending', 'processing') }
    # Earnings still owing the provider a call.
    # Reversals are excluded for the same reason the job excludes them: their
    # amount is negative, and sending one as a transfer pays the seller the
    # money it exists to take back.
    scope :awaiting_provider, -> { earnings.retryable.where(payout_id: nil, earlier_refunds_pending: false) }
    # Earnings whose workflow stopped before taking back what was refunded
    # earlier. Not sent to the provider until that is done.
    scope :owing_earlier_refunds, -> { earnings.where(earlier_refunds_pending: true) }
    # Reversals still owing the provider a call: refused, or waiting for their
    # earning to reach the provider first. Kept apart from `awaiting_provider`
    # so a caller has to choose `reverse!` for these by name.
    #
    # A reversal of an earning nobody can account for waits with it: there is
    # nothing to take back from until a person settles what happened.
    scope :reversals_awaiting_provider, lambda {
      reversals_only.retryable.where(payout_id: nil).
        where.not(reversed_from_id: Spree::SellerTransfer.with_status('unresolved').select(:id))
    }
    # Earned and confirmed, but not yet swept into a settlement — what the next
    # payout will pick up.
    scope :unsettled, -> { completed.where(payout_id: nil) }
    # Rows whose money can be paid out in this currency. A seller's account
    # settles in its own currency, so what a payout can move is the settled
    # currency, not the one the sale was priced in.
    scope :settling_in, ->(currency) { where(settled_currency: currency) }

    # What these rows are worth in the currency they settle in.
    #
    # @return [BigDecimal]
    def self.settlement_total
      sum(:settled_amount)
    end

    # The currencies this seller can actually be paid in.
    #
    # @return [Array<String>]
    def self.settlement_currencies
      distinct.pluck(:settled_currency)
    end

    self.whitelisted_ransackable_attributes = %w[amount currency kind status provider reference created_at seller_id order_id payout_id]
    search_by :reference
    # Filtered by the provider's API shorthand (`system`); the column holds
    # its class name.
    ransacker :provider, formatter: ->(value) { Spree::ApiTyped.class_name_for(Spree.payout_providers, value) } do |parent|
      parent.table[:provider]
    end
    # No `order`: filtering through it reaches the buyer's email and address,
    # which a payouts-only caller may not read. `order_id` covers the lookup.
    self.whitelisted_ransackable_associations = %w[seller payout refund]

    extend Spree::DisplayMoney
    money_methods :amount

    # What is left of this earning to give back.
    #
    # Original less what reversals have already taken, floored at zero — a
    # refund can never claw back more than the seller was credited, however
    # many times the order is refunded.
    #
    # @return [BigDecimal]
    def reversible_amount
      return 0.to_d unless earning?

      [amount - reversals.sum(:amount).abs, 0].max
    end

    # The provider that moved this row's money, not whichever one the store
    # uses now. A marketplace that changes provider still has money sitting
    # with the old one, and asking the new one to reverse a transfer it never
    # made leaves the original standing.
    #
    # No silent fallback when that provider is no longer installed: handing
    # the row to a different one would mark it done while the money stayed
    # where it was. An operator has to know.
    #
    # @return [Spree::PayoutProvider::Base]
    # @raise [Spree::Core::GatewayError] when the provider is not registered
    def payout_provider_instance
      configured = Spree::ApiTyped.registered_class(Spree.payout_providers, provider)
      raise Spree::Core::GatewayError, "Payout provider #{provider} is not registered" if configured.nil?

      configured.new
    end

    # The settlement a reversal of part of this earning records.
    #
    # A clawback has to settle where its earning settled. Payouts are swept by
    # settlement currency, so a reversal left in the sale's currency would
    # never join the batch that pays the earning it cancels — the seller would
    # be paid in full for goods that came back.
    #
    # Prorated from this earning's settled figure rather than converted at
    # today's rate, so the money comes back at the rate it went out at. Each
    # reversal settles what all the settled reversals so far are worth, less
    # what the others recorded, so reversals rounded one by one settle to the
    # same cent as one would, whatever order they settle in.
    #
    # @param part [BigDecimal] how much of this earning is reversed, positive
    # @param reversal [Spree::SellerTransfer, nil] the reversal being settled,
    #   when it is already written, so it does not count itself
    # @return [Hash] negative `settled_amount` and `settled_currency`
    def reversal_settlement(part, reversal = nil)
      return {} if settled_amount.blank? || amount.zero?

      settled = reversals.where(settled_currency: settled_currency).where.not(settled_amount: nil)
      settled = settled.where.not(id: reversal.id) if reversal&.persisted?
      # One read, so both totals see the same rows.
      reversed, recorded = settled.pick(self.class.arel_table[:amount].sum, self.class.arel_table[:settled_amount].sum)
      precision = Spree::Money::Rounding.precision(settlement_currency)
      worth = Spree::Money::Rounding.quantize(settled_amount * (part - reversed.to_d) / amount, precision)

      {
        settled_amount: -[worth + recorded.to_d, 0].max,
        settled_currency: settled_currency
      }
    end

    # @return [Boolean]
    def earning?
      kind == 'earning'
    end

    # What the seller's account actually holds for this row, and in what.
    #
    # A sale is priced in the customer's currency; an account settles in its
    # own, and the provider converts on the way in. Both are recorded facts —
    # Spree holds no exchange rates and converts nothing.
    #
    # @return [BigDecimal]
    def settlement_amount
      settled_amount
    end

    # @return [String]
    def settlement_currency
      settled_currency
    end

    # @return [Boolean] whether the provider converted this on the way in
    def converted?
      settled_currency != currency
    end

    private

    def assume_settled_as_sold
      self.settled_amount = amount if settled_amount.nil?
      self.settled_currency = currency if settled_currency.blank?
    end
  end
end
