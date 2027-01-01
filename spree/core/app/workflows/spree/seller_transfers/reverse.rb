module Spree
  module SellerTransfers
    # Takes back part of what a seller earned, after a refund.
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
      #   back; capped at what is left of it. A store credit is taken at the
      #   amount it holds when the reversal is written.
      # @param refund [Spree::Refund, nil] what caused the clawback. The
      #   reversal's natural key, so a redelivered event reverses once.
      # @param store_credit [Spree::StoreCredit, nil] the same, for a refund
      #   given as store credit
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
        existing = recorded_reversal
        halt!(existing) if existing.present?
      end

      # The refund or store credit that gave the money back, as the columns
      # that make its reversal unique. Nil for a reversal nothing names.
      def cause_key
        return { refund_id: refund.id } if refund
        return { store_credit_id: store_credit.id } if store_credit

        nil
      end

      # What can name the lines the money was given back for: the refund, or
      # the return, claim or exchange a store credit was issued for.
      def line_source
        refund || store_credit&.originator
      end

      # Bounded and written under the earning's own lock, so two refunds
      # landing together cannot each read the same untouched earning and each
      # take the whole of it. The unique indexes on `refund_id` and
      # `store_credit_id` cover the other race — the same refund arriving
      # twice — and resolve to the row that won rather than failing the caller.
      def build_reversal
        @reversal = write_reversal
        # Nothing was written. When the same refund got here first and took
        # all that was left, its reversal is the answer, as on any replay.
        halt!(recorded_reversal || order) if @reversal.nil?
      rescue ActiveRecord::RecordNotUnique
        # Only a keyed reversal can collide, since those indexes are what
        # make it unique. Re-raising anything else keeps the real error
        # visible rather than replacing it with a lookup that cannot succeed.
        raise if cause_key.nil?

        halt!(Spree::SellerTransfer.reversals_only.find_by!(cause_key))
      end

      def recorded_reversal
        Spree::SellerTransfer.reversals_only.find_by(cause_key) if cause_key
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
        attributed_share(refunded) || blended_share(refunded)
      end

      # What the named lines actually earned, scaled to what this refund paid.
      #
      # The scaling is not a refinement: one return is refunded once per payment
      # it draws on, and every one of those refunds names the same lines. Taking
      # them at face value would claw the same units back once per payment.
      # Scaling also absorbs an operator who refunded a different amount than the
      # lines are worth — a restocking fee, or goodwill on top.
      #
      # Nil when the refund names nothing, which sends the caller to the blend.
      def attributed_share(refunded)
        amounts = line_source.try(:refunded_line_amounts)
        return if amounts.blank?

        gross = amounts.values.sum.to_d
        return if gross <= 0

        taxes = line_source.try(:refunded_line_taxes) || {}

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

        # Rounded one by one, the parts of one settlement could take a cent
        # more or less between them than one refund would. So each part takes
        # what it and the parts already reversed earned together, less what
        # those parts actually took. Kept within a cent of its own share, so
        # history this cannot account for moves it a cent at most.
        rate = earnings.sum / gross
        own = refunded.to_d.abs * rate
        # A fixed commission can exceed its line, which then earned nothing.
        return 0 unless own.positive?

        given_back, taken = reversed_before
        cent = 1.to_d / (10**Spree::Money::Rounding.precision(@earning.currency))
        (quantize((given_back * rate) + own) - taken).clamp([quantize(own) - cent, 0].max, quantize(own) + cent)
      end

      # What the same return, claim or exchange gave back through its other
      # refunds and store credits that already have a reversal, and what those
      # reversals took. Read under the earning's lock. A credit withdrawn after
      # its reversal still counts, since that reversal stands.
      def reversed_before
        originator = (refund || store_credit).originator
        refunds = Spree::Refund.where(originator: originator).where.not(id: refund&.id)
        credits = Spree::StoreCredit.with_deleted.where(originator: originator).where.not(id: store_credit&.id)
        reversals = @earning.reversals.where(refund_id: refunds.select(:id)).
                    or(@earning.reversals.where(store_credit_id: credits.select(:id)))

        given_back = refunds.where(id: reversals.select(:refund_id)).sum(:amount).to_d +
                     credits.where(id: reversals.select(:store_credit_id)).sum(:amount).to_d
        [given_back, -reversals.sum(:amount).to_d]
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
        # A transaction of its own, so a reversal that loses to the same
        # refund arriving twice undoes only itself and the caller's
        # transaction can still read the one that won.
        @earning.with_lock(requires_new: true) do
          given_back = amount_given_back
          next nil if given_back.nil?

          bounded = [seller_share_of(given_back), @earning.reversible_amount].min
          next nil if bounded <= 0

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

      # A store credit is read again under its own row lock, which the Admin
      # API holds while it changes or deletes one. So the reversal is written
      # for the amount the credit keeps, and not at all for one withdrawn
      # before this ran.
      #
      # @return [BigDecimal, Numeric, nil]
      def amount_given_back
        return amount if store_credit.nil?

        store_credit.lock!
        store_credit.deleted? ? nil : store_credit.amount
      rescue ActiveRecord::RecordNotFound
        nil
      end

      # Asked of the provider that made the earning — see
      # {Spree::SellerTransfer#payout_provider_instance}. The row is read
      # again first: an earning nobody had sent can be given to another
      # provider between the write above and this call, and its reversals
      # go with it. A row that no longer waits was taken on by the job that
      # sends the earning, so it is left as that job recorded it.
      def execute_reversal
        return unless reversal.reload.pending?

        reversal.payout_provider_instance.reverse!(reversal)
      rescue Spree::Core::AmbiguousGatewayError => e
        # Whether the clawback happened is the provider's to say. Recorded as
        # such rather than as a refusal, so an operator reconciling knows which
        # rows are questions and which are simply owed.
        record_while_waiting('unresolved')
        Rails.error.report(e, handled: true, context: { seller_transfer_id: reversal.id }, source: 'spree.core')
        failure(reversal, e.message)
      rescue StandardError => e
        # Left retryable: `ExecutePendingJob` asks the provider again.
        record_while_waiting('processing')
        Rails.error.report(e, handled: true, context: { seller_transfer_id: reversal.id }, source: 'spree.core')
        failure(reversal, e.message)
      end

      # Only on a row still waiting. The job that sends the earning can
      # finish the reversal while this call is out, and what it recorded
      # then is the answer.
      def record_while_waiting(status)
        Spree::SellerTransfer.retryable.where(id: reversal.id).update_all(status: status, updated_at: Time.current)
        reversal.reload
      end
    end
  end
end
