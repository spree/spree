module Spree
  module Api
    module V3
      module Admin
        module Sellers
          # Settling one seller by hand.
          #
          # The scheduled sweep runs on each seller's own interval and skips
          # anyone set to `manual` — that setting means "the operator decides
          # when", and this is where they decide it. It is open to every seller
          # rather than only the manual ones, because paying someone early is
          # a reasonable thing to want and the sweep claims transfers inside a
          # transaction, so a hand-run racing the scheduled one cannot settle
          # the same earning twice.
          #
          # One payout per currency the seller is owed in: nothing is ever
          # converted between them, so a seller trading in two is settled in
          # each.
          #
          # What settling does depends on the store's payout provider, so a
          # caller that names the provider its operator confirmed is refused
          # when the store has switched since, rather than settling under one
          # the operator was not told about.
          class PayoutsController < Admin::BaseController
            scoped_resource :payouts

            before_action :set_seller
            before_action :ensure_confirmed_payout_provider

            # POST /api/v3/admin/sellers/:seller_id/payouts
            def create
              settled, failures = sweep_each_currency

              if settled.any?
                # A provider that refused one currency must not be silent just
                # because another went through: the payout row exists and is
                # failed or unresolved, and an operator reading "settled" would
                # not know to go looking for it.
                transfer_counts = Spree::SellerTransfer.where(payout_id: settled.map(&:id)).group(:payout_id).count
                body = { data: settled.map { |payout| serialize_payout(payout, transfer_counts) } }
                body[:meta] = { failures: failures } if failures.any?

                render json: body, status: :created
              elsif failures.any?
                render_error(
                  code: ErrorHandler::ERROR_CODES[:validation_error],
                  message: failures.map { |failure| failure[:message] }.join(' '),
                  status: :unprocessable_content
                )
              else
                # Every guard the sweep applies — no payout account, nothing
                # unsettled, below the seller's minimum — ends the same way
                # from here: there was nothing to send. Saying so is more use
                # than a success that produced no payout.
                render_error(
                  code: ErrorHandler::ERROR_CODES[:validation_error],
                  message: I18n.t('spree.seller_payout_nothing_to_settle'),
                  status: :unprocessable_content
                )
              end
            end

            protected

            def model_class
              Spree::SellerPayout
            end

            private

            def set_seller
              @seller = current_store.sellers.find_by_prefix_id!(params[:seller_id])
              authorize! :update, Spree::SellerPayout
            end

            def ensure_confirmed_payout_provider
              confirmed = params[:payout_provider]
              provider = current_store.payout_provider_class
              return if confirmed.blank? || confirmed.to_s == provider.api_type

              render_error(
                code: ErrorHandler::ERROR_CODES[:payout_provider_changed],
                message: I18n.t('spree.seller_payout_provider_changed', provider: provider.display_name),
                status: :conflict
              )
            end

            # Three outcomes per currency, and they are not interchangeable.
            #
            # A halted sweep answers *successfully* with the seller rather than
            # a payout — that is how the workflow says "nothing to settle" — so
            # a type check is what separates it from a real settlement. A
            # failed one means the provider refused after a payout row was
            # written, which is the outcome an operator most needs told.
            #
            # @return [Array(Array<Spree::SellerPayout>, Array<Hash>)]
            def sweep_each_currency
              settled = []
              failures = []

              currencies_owed.each do |currency|
                result = Spree.seller_payout_sweep_workflow.call(seller: @seller, currency: currency)

                if !result.success?
                  failures << { currency: currency, message: result.error.to_s }
                elsif result.value.is_a?(Spree::SellerPayout)
                  settled << result.value
                end
              end

              [settled, failures]
            end

            def currencies_owed
              @seller.payable_currencies
            end

            def serialize_payout(payout, transfer_counts)
              Spree.api.admin_seller_payout_serializer.new(payout, params: { store: current_store, transfer_counts: transfer_counts }).to_h
            end
          end
        end
      end
    end
  end
end
