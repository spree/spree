module Spree
  module SellerTransfers
    # Takes back part of what a seller earned, after a refund or after store
    # credit was issued against their order.
    #
    # Written as its own negative row rather than by editing the earning, so
    # what a seller has earned is always the sum of their transfers and the
    # history stays readable. If the earning was already settled in a closed
    # payout, the reversal simply lands in the next period — a settlement that
    # happened is never rewritten.
    #
    # The ledger row is written in every tier. Whether money is actually pulled
    # back is the provider's business, and the built-in one pulls back nothing.
    class Reverse < Spree::Workflow
      hooks :validate, :after_reverse

      attr_reader :reversal

      # @param order [Spree::Order] the seller order being refunded
      # @param amount [BigDecimal, Numeric] how much of the earning to take
      #   back; capped at what is left of it
      # @param refund [Spree::Refund, nil] what caused the clawback. The
      #   reversal's natural key, so a redelivered event reverses once.
      # @param store_credit [Spree::StoreCredit, nil] the same, for money given
      #   back as credit — which writes no refund
      # @return [Spree::ServiceModule::Result] value is the reversal, or the
      #   order when there was nothing to reverse
      def perform(order:, amount:, refund: nil, store_credit: nil)
        super

        step :find_earning
        step :replay_existing
        run_hooks :validate

        step :build_reversal
        external_step :execute_reversal
        run_hooks :after_reverse

        success(reversal)
      end

      private

      def find_earning
        @earning = Spree::SellerTransfer.earnings.find_by(order_id: order.id)
        # Nothing was ever credited — the order was refunded before it shipped,
        # which is the ordinary case and not an error.
        halt!(order) if @earning.nil?
      end

      # An event can be delivered twice, and a job can retry.
      def replay_existing
        return if cause_key.nil?

        existing = Spree::SellerTransfer.reversals_only.find_by(cause_key)
        halt!(existing) if existing.present?
      end

      def cause
        refund || store_credit
      end

      def cause_key
        if refund
          { refund_id: refund.id }
        elsif store_credit
          { store_credit_id: store_credit.id }
        end
      end

      # Bounded and written under the earning's own lock, so two refunds
      # landing together cannot each read the same untouched earning and each
      # take the whole of it. The unique indexes on `refund_id` and
      # `store_credit_id` cover the other race — the same cause arriving twice —
      # and resolve to the row that won rather than failing the caller.
      def build_reversal
        @reversal = write_reversal
        halt!(order) if @reversal.nil?
      rescue ActiveRecord::RecordNotUnique
        # Only a reversal keyed on its cause can collide, since those indexes
        # are what make it unique. Re-raising anything else keeps the real
        # error visible rather than replacing it with a lookup that cannot
        # succeed.
        raise if cause_key.nil?

        halt!(Spree::SellerTransfer.reversals_only.find_by!(cause_key))
      end

      # The seller's share of a refunded amount.
      #
      # A refund is the customer's gross figure — it carries the tax and the
      # marketplace's commission, while the seller only ever received their net
      # cut. Taking the gross back would charge them the commission on goods
      # that came back, so what comes back is always the seller's share of it.
      #
      # Which share depends on what the refund can say about itself. A return or
      # a claim names the lines it paid for, and those lines earned a knowable
      # amount. Anything else — a manual refund, a cancellation — is only an
      # amount against an order, and the order's own ratio is the best available
      # answer.
      def seller_share_of(refunded)
        refunded = refunded.to_d.abs
        named = named_lines
        return blended_share(refunded) if named.nil?

        before = given_back_before
        settled_share(before + refunded, *named) - settled_share(before, *named)
      end

      # What a settlement of this size takes from the seller in total. Each row
      # is charged the change in it, so rows rounded one by one add up to the
      # same cent as one refund would. Never below zero: a fixed commission can
      # exceed its line, and a row that takes nothing must not cancel the next.
      def settled_share(settled, gross, earned)
        within = settled.clamp(0, gross)
        [quantize(earned * within / gross) + blended_share(settled - within), 0].max
      end

      # What the named lines are worth and what they earned the seller, or nil
      # when the refund names nothing, which sends the caller to the blend.
      #
      # Money going back is charged at the lines' own rate up to what they are
      # worth, which also absorbs a restocking fee. One settlement can be paid
      # in several rows — a return refunded once per payment it draws on — and
      # every row names the same lines, so each takes the part of the lines the
      # siblings already clawed back left. Money beyond the lines is charged at the order's
      # ratio: the line amounts are entered by whoever settles the claim, often
      # the seller, and would otherwise pick the rate the excess is charged at.
      def named_lines
        amounts = attributable_lines(:refunded_line_amounts)
        return if amounts.blank?

        gross = amounts.values.sum.to_d
        return if gross <= 0

        taxes = attributable_lines(:refunded_line_taxes)

        # Nil from any line means the attribution cannot be trusted whole, so
        # the blend answers for the refund rather than part of it.
        earnings = amounts.map do |line_item_id, amount|
          if taxes.key?(line_item_id)
            line_goods_earning(line_item_id, amount.to_d, taxes[line_item_id].to_d)
          else
            line_earning(line_item_id, amount.to_d)
          end
        end
        return if earnings.any?(&:nil?)

        [gross, earnings.sum]
      end

      # What the same settlement has already been clawed back for, whether it
      # went back to the card or as store credit. Only rows with a reversal
      # count: a refund the provider has not answered yet, or one that failed,
      # reserves none of the named lines. Read under the earning's lock, so
      # however the rows arrive their parts add up to the lines once.
      def given_back_before
        reversed = lambda do |scope, key, current|
          scope.where(originator: cause.originator).where.not(id: current&.id).
            where(id: @earning.reversals.select(key)).sum(:amount).to_d
        end

        reversed.call(Spree::Refund, :refund_id, refund) +
          reversed.call(Spree::StoreCredit, :store_credit_id, store_credit)
      end

      # Read off whatever asked for the money back — a return or a claim names
      # its lines; a manual refund or an exchange does not.
      def attributable_lines(reader)
        source = cause&.originator
        source.respond_to?(reader) ? source.public_send(reader) : {}
      end

      def blended_share(refunded)
        paid = order.total.to_d
        return refunded.to_d.abs if paid.zero?

        quantize(refunded.to_d.abs * (@earning.amount / paid))
      end

      # What one line's refunded value earned the seller: their money less the
      # commission charged on it, and less the consumer tax when the marketplace
      # remits it — mirroring how the earning itself was worked out.
      #
      # The commission comes from the row written against that line at
      # placement, not from today's rate: rates change, a clamped fee is not the
      # rate times the base, and a fixed rate is charged per unit.
      #
      # This is the reading for a refund that cannot say how much tax it gave
      # back — a return or claim opened before they carried tax.
      def line_earning(line_item_id, amount)
        line_item = order_line_items[line_item_id]
        paid = line_item&.amount.to_d
        # A line this order does not carry, or one worth nothing, says nothing
        # about what the seller earned. Answering the gross would claw back the
        # commission and the tax they never received, which is the whole thing
        # this is here to avoid, so the caller falls back to the order's ratio.
        return if paid.zero?

        # Only ever a fraction of the line, so a clamped commission is divided
        # rather than reasoned about — the best available attribution.
        share = amount / paid
        earned = amount - (commission_totals[line_item_id].to_d * share)
        earned -= line_item.tax_total.to_d * share if order.seller&.tax_remittance == 'platform'
        earned
      end

      # The same for a refund that knows the tax it gave back on the line. The
      # goods in it are measured against the line's worth before tax, after
      # discounts, and carry their share of the commission; the tax goes back
      # only when the seller collected it — when the marketplace remits it, the
      # seller never had it to return.
      def line_goods_earning(line_item_id, amount, tax)
        line_item = order_line_items[line_item_id]
        worth = line_item ? [line_item.discounted_amount.to_d, 0].max - line_item.included_tax_total.to_d : 0.to_d
        return unless worth.positive?

        goods = amount - tax
        earned = goods - (commission_totals[line_item_id].to_d * goods / worth)
        earned += tax unless order.seller&.tax_remittance == 'platform'
        earned
      end

      def order_line_items
        @order_line_items ||= order.line_items.index_by(&:id)
      end

      def commission_totals
        @commission_totals ||= Spree::CommissionLine.for_line_items.
                               where(line_item_id: order_line_items.keys).
                               pluck(:line_item_id, :total).to_h
      end

      def quantize(amount)
        Spree::Money::Rounding.quantize(amount, Spree::Money::Rounding.precision(@earning.currency))
      end

      # Nil when there is nothing left to take back, which the caller turns
      # into a halt outside the transaction — `halt!` refuses to run inside one.
      def write_reversal
        @earning.with_lock do
          bounded = [seller_share_of(amount), @earning.reversible_amount].min
          # A refund that earned the seller nothing still writes its row while
          # there is earning left: the row is how its siblings know it used
          # its part of the named lines.
          next nil if bounded.negative? || (bounded.zero? && (cause_key.nil? || @earning.reversible_amount.zero?))

          Spree::SellerTransfer.create!(
            {
              store: @earning.store,
              seller: @earning.seller,
              order: order,
              reversed_from: @earning,
              refund: refund,
              store_credit: store_credit,
              # Negative, so what a seller has earned is the plain sum of the rows.
              amount: -bounded,
              currency: @earning.currency,
              kind: 'refund_reversal',
              provider: @earning.provider,
              status: 'pending'
            }.merge(@earning.reversal_settlement(bounded))
          )
        end
      end

      # Asked of the provider that made the earning — see
      # {Spree::SellerTransfer#payout_provider_instance}.
      def execute_reversal
        @earning.payout_provider_instance.reverse!(reversal)
      rescue Spree::Core::AmbiguousGatewayError => e
        # Whether the clawback happened is the provider's to say. Recorded as
        # such rather than as a refusal, so an operator reconciling knows which
        # rows are questions and which are simply owed.
        reversal.update!(status: 'unresolved')
        Rails.error.report(e, handled: true, context: { seller_transfer_id: reversal.id }, source: 'spree.core')
        failure(reversal, e.message)
      rescue StandardError => e
        # Left retryable: `ExecutePendingJob` asks the provider again.
        reversal.update!(status: 'processing')
        Rails.error.report(e, handled: true, context: { seller_transfer_id: reversal.id }, source: 'spree.core')
        failure(reversal, e.message)
      end
    end
  end
end
