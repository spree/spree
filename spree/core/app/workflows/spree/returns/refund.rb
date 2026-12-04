module Spree
  module Returns
    # Gives the customer their money back.
    #
    # Not every refund is a network call. Store credit is an internal ledger
    # write, so it stays inside the transaction that marks the return
    # refunded; a gateway refund runs as an `external_step` after it. Sending
    # a pure database write outside the transaction would open a window where
    # a crash leaves a refunded return with no credit issued.
    class Refund < Spree::Workflow
      include Spree::Refunds::OrderPayments
      include Spree::Refunds::TaxCredit

      hooks :validate, :before_refund, :after_refund

      # Refunds created by this run — hook handlers read them.
      attr_reader :refunds

      # @param return_record [Spree::Return] must be received
      # @param amount [BigDecimal, Numeric, nil] defaults to what the return
      #   is still owed
      # @param refund_method [String] 'original_payment' or 'store_credit'
      # @param refunder [Object, nil] who is issuing it (see Spree.actor_classes)
      def perform(return_record:, amount: nil, refund_method: 'original_payment', refunder: nil)
        super

        @refunds = []
        step :ensure_refundable
        step :resolve_amount

        run_hooks :validate
        run_hooks :before_refund

        step :settle_tax unless @amount_to_refund.zero?

        # Nothing is owed (a free gift sent back), so the return closes
        # without a refund row, store credit or tax credit.
        if @amount_to_refund.zero?
          step :mark_refunded
        elsif internal_refund?
          ApplicationRecord.transaction do
            step :issue_store_credit
            step :mark_refunded
          end
        else
          external_step :refund_at_gateway
          step :mark_refunded
        end

        external_step :refund_tax unless @amount_to_refund.zero?
        step :cancel_returned_gift_cards
        step :revoke_returned_digital_links
        run_hooks :after_refund
        return_record.publish_event('return.refunded')
        success(return_record.reload)
      end

      private

      # Credits the returned items against the filed tax document, keyed to the
      # original supply date rather than today's — the rate that applied then is
      # the rate to credit back.
      #
      # Only lines that actually arrived are credited: a customer who announced
      # three items and sent two must not have tax credited on the third.
      #
      # The refunded amount goes with them, because it can be less than those
      # lines are worth — a restocking fee, or an agreed part-refund. Without it
      # a provider would credit the tax on goods whose value the merchant kept.
      # Reported rather than raised, as filing and voiding are: the money has
      # moved and the return is marked refunded by now, and `return.refunded`
      # follows — so raising failed a refund that had gone through, and lost the
      # event with it.
      def refund_tax
        received = return_record.return_line_items.select { |line| line.refund_amount.positive? }
        return if received.empty?

        file_tax_credit(return_record, received, @amount_to_refund)
      end

      # Rewrites the credit rows for what actually goes back — the units that
      # arrived, and of those only the part of their worth being refunded —
      # before any money moves, so the refund carries exactly the tax the rows
      # record.
      def settle_tax
        lines = return_record.return_line_items.to_a
        short = @amount_to_refund < return_record.refund_total
        amounts = allocate_refund(@amount_to_refund, lines.index_with(&:refund_amount), return_record.currency) if short

        with_tax_provider(return_record) { return_record.settle_tax!(amounts: amounts) }
        @tax_amount = return_record.credited_tax_total
      end

      def internal_refund?
        refund_method.to_s == 'store_credit'
      end

      def ensure_refundable
        unless Spree::RefundMethods.valid?(refund_method)
          # :base, not :refund_method — it is a workflow argument, not an
          # attribute, and ActiveModel raises when an error names one that
          # does not exist on the record.
          return_record.errors.add(:base, :invalid_refund_method,
                           message: I18n.t('spree.errors.messages.invalid_refund_method'))
          failure(return_record)
        end
        failure(return_record, :not_received) unless return_record.received?
      end

      # Only what actually came back is refundable — a customer who sent two of
      # three items gets two items' worth. One figure serves as both the
      # default and the ceiling, so a caller naming an amount cannot ask for
      # more than a caller who names none would get. Zero is accepted only when
      # zero is owed, so a return the customer is owed money on cannot be
      # closed without paying them.
      def resolve_amount
        refundable = return_record.refundable_total.to_d
        @amount_to_refund = amount ? amount.to_d : refundable

        failure(return_record, :refund_amount_negative) if @amount_to_refund.negative?
        failure(return_record, :refund_amount_required) if @amount_to_refund.zero? && refundable.positive?
        failure(return_record, :refund_exceeds_balance) if @amount_to_refund > refundable
      end

      def issue_store_credit
        @refunds = issue_refund_store_credit(
          order: return_record.order,
          amount: @amount_to_refund,
          record: return_record,
          memo: "Return #{return_record.number}",
          refunder: refunder
        )
      end

      # Each refund row commits, then Refund#perform! credits it at the
      # gateway — explicitly, never from a callback.
      def refund_at_gateway
        @refunds = refund_order_payments(
          order: return_record.order,
          amount: @amount_to_refund,
          record: return_record,
          refunder: refunder,
          tax_amount: @tax_amount
        )

        failure(return_record, :no_refundable_payments) if @refunds.empty?
      end

      # A refunded gift card line takes its unused cards back with it, up to
      # the units returned. A card the recipient has spent from is left alone
      # and the refund still goes through, as on Shopify.
      def cancel_returned_gift_cards
        return_record.return_line_items.includes(line_item: { variant: :product }).find_each do |return_line_item|
          line_item = return_line_item.line_item
          next unless line_item&.gift_card?

          line_item.gift_cards.where(status: 'active', amount_used: 0).limit(return_line_item.credited_quantity).each do |gift_card|
            Spree.gift_card_cancel_workflow.call(gift_card: gift_card)
          end
        end
      end

      # The returned units' downloads go back with them: of each file on a
      # returned item, only as many links stay standing as the units every
      # refunded return has left the customer. Counting across returns rather
      # than taking this return's units off again means a link a merchant
      # already revoked for one of those units is not followed by another.
      # Reported rather than raised, as the tax credit is: the money has moved.
      def revoke_returned_digital_links
        line_item_ids = return_record.return_line_items.filter_map(&:line_item_id).uniq
        return if line_item_ids.empty?

        credited = Spree::ReturnLineItem.joins(:return).
                   where(line_item_id: line_item_ids, Spree::Return.table_name => { status: 'refunded' }).
                   includes(:return).
                   each_with_object(Hash.new(0)) { |line, sums| sums[line.line_item_id] += line.credited_quantity }
        quantities = Spree::LineItem.where(id: line_item_ids).pluck(:id, :quantity).to_h
        standing = Spree::DigitalLink.not_revoked.where(line_item_id: line_item_ids).order(:id).
                   pluck(:id, :line_item_id, :digital_asset_id)

        to_revoke = standing.group_by { |_, line_item_id, asset_id| [line_item_id, asset_id] }.
                    flat_map do |(line_item_id, _), links|
                      keep = [quantities[line_item_id].to_i - credited[line_item_id], 0].max
                      links.drop(keep).map(&:first)
                    end
        Spree::DigitalLink.where(id: to_revoke).revoke_all! if to_revoke.any?
      rescue StandardError => e
        Rails.error.report(e, context: { return_id: return_record.id }, source: 'spree.returns.refund')
      end

      def mark_refunded
        return_record.update!(status: 'refunded', refunded_at: Time.current)
      end
    end
  end
end
