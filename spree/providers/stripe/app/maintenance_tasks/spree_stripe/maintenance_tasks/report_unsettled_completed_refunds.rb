module SpreeStripe
  module MaintenanceTasks
    # Lists refunds Spree holds as completed that Stripe reports as failed,
    # canceled, still pending or waiting for action. Before 6.2 a refund Stripe
    # answered as pending was saved as completed, and nothing changed it when
    # Stripe failed it.
    #
    # Reads only: it changes no record and sends Stripe nothing but list
    # requests, so the merchant decides what to do with each refund it names.
    #
    # One refused key, such as a rotated one, is reported and does not stop the
    # other gateways.
    class ReportUnsettledCompletedRefunds < Spree::MaintenanceTask
      UNSETTLED_STATUSES = %w[failed canceled pending requires_action].freeze
      PAGE_SIZE = 100
      # Stripe creates a refund just before Spree saves it, and the two clocks
      # can differ, so the listing starts a little before the oldest refund.
      CLOCK_MARGIN = 1.hour

      def collection
        SpreeStripe::Gateway.order(:id)
      end

      def process(gateway)
        refunds = completed_refunds(gateway)
        oldest = refunds.minimum(:created_at)
        return if oldest.nil?
        return tally(:no_secret_key) if gateway.preferred_secret_key.blank?

        refunds_count = refunds.count
        tally(:refunds_checked, refunds_count)
        found = 0
        each_stripe_page(gateway, created_since: oldest - CLOCK_MARGIN) do |stripe_refunds|
          found += refunds.where(transaction_id: stripe_refunds.map(&:id)).count
          report_unsettled(refunds, stripe_refunds)
        end
        # Made under another Stripe account or key, so this one cannot see them.
        tally(:not_found_at_stripe, refunds_count - found) if found < refunds_count
      rescue Stripe::StripeError => e
        Rails.error.report(e, handled: true, context: { payment_method_id: gateway.id }, source: 'spree_stripe')
        tally(:failed_to_check)
      end

      private

      def completed_refunds(gateway)
        Spree::Refund.completed_or_unset.
          where(payment_id: Spree::Payment.where(payment_method_id: gateway.id).select(:id)).
          where.not(transaction_id: [nil, ''])
      end

      def each_stripe_page(gateway, created_since:)
        params = { created: { gte: created_since.to_i }, limit: PAGE_SIZE }

        loop do
          page = Stripe::Refund.list(params, gateway.api_options)
          yield page.data
          break unless page.has_more && page.data.any?

          params = params.merge(starting_after: page.data.last.id)
        end
      end

      def report_unsettled(refunds, stripe_refunds)
        unsettled = stripe_refunds.select { |stripe_refund| stripe_refund.status.in?(UNSETTLED_STATUSES) }.index_by(&:id)
        return if unsettled.empty?

        refunds.where(transaction_id: unsettled.keys).includes(:order, :payment).find_each do |refund|
          stripe_status = unsettled[refund.transaction_id].status
          report("#{refund.prefixed_id} of order #{refund.order&.number}: Stripe refund #{refund.transaction_id} " \
                 "for #{refund.display_amount} is #{stripe_status} at Stripe but completed in Spree.")
          tally("stripe_#{stripe_status}")
        end
      end

      # The CLI runs a task inline, so each line reaches the operator there.
      def report(line)
        if run&.initiated_via == 'cli'
          $stdout.puts(line)
        else
          Rails.logger.info("[report_unsettled_completed_refunds] #{line}")
        end
      end
    end
  end
end
