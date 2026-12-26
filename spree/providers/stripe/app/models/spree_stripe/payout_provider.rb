module SpreeStripe
  # Pays sellers through Stripe Connect.
  #
  # The marketplace charges the customer on its own account, then moves each
  # seller's share to their connected account as the goods go out. Two things
  # make that work and are worth naming:
  #
  # **The transfer names the charge that funds it.** Stripe's `source_transaction`
  # ties a transfer to a specific charge, so the money moves as soon as that
  # charge settles rather than waiting for the platform's own balance to cover
  # it — a marketplace should not have to float its sellers.
  #
  # **Settlement is Spree's schedule, paid from the connected account.**
  # {#pay!} creates a Stripe payout on the seller's own account, which sends
  # their balance to their bank, and the `payout.paid` webhook confirms when it
  # landed.
  #
  # Every call carries an idempotency key derived from the ledger row, so a
  # retry finds the movement it already made instead of making a second. That
  # holds only while Stripe keeps the record, which is a day — so a call whose
  # answer was lost is reported as ambiguous rather than failed, and core
  # holds the settlement instead of retrying it later on a key that has since
  # expired.
  class PayoutProvider < Spree::PayoutProvider::Base
    # Stripe is looking at the account, and there is nothing the seller can do
    # about it — different words and no button, rather than an invitation to
    # go round the same flow again.
    PENDING_REASONS = %w[under_review requirements.pending_verification platform_paused].freeze

    # Failures that leave the answer with Stripe rather than in the response,
    # so core must not assume the money stayed put.
    #
    # A dropped connection or a timeout may have arrived all the same. An
    # `APIError` is Stripe's own 5xx, which says nothing about whether the
    # request was processed before it broke. An `IdempotencyError` means the
    # key is already held against different parameters, so *something* was
    # recorded under it.
    #
    # `Stripe::APIError` is spelled with a capitalised initialism; there is no
    # `Stripe::ApiError`, and naming one in a rescue raises NameError at the
    # moment the rescue is needed.
    # Metadata key holding the account an earning's transfer was sent to.
    # See {.sending_to}.
    SENDING_TO_KEY = 'stripe_sending_to'.freeze

    AMBIGUOUS_ERRORS = [
      Stripe::APIConnectionError,
      Stripe::APIError,
      Stripe::IdempotencyError
    ].freeze

    # Stripe's answer when the platform's key cannot reach a connected account
    # at all: the account was deleted, the seller revoked the platform, or the
    # store has since connected a different Stripe account than the one that
    # opened it. Unlike an outage this does not pass — asking again gets the
    # same refusal — so the seller has to be onboarded again.
    #
    # Stripe sends it as a 403, which the gem raises as a PermissionError, but
    # so is a restricted key missing a permission; only the account refusal
    # carries `account_invalid` or names the account it cannot reach.
    UNREACHABLE = :unreachable
    private_constant :UNREACHABLE

    def self.unreachable_account_error?(error)
      return false unless error.is_a?(Stripe::StripeError)

      error.code == 'account_invalid' ||
        (error.is_a?(Stripe::PermissionError) && error.message.to_s.include?('does not have access to account'))
    end

    def self.display_name
      'Stripe Connect'
    end

    # Matches the Stripe gateway's own integration key, so a seller's Connect
    # account is filed under the same name the rest of the gem uses.
    def self.reference_system
      'stripe'
    end

    # A seller must hold a connected account before anything can be sent to
    # them, so core will not credit one who does not.
    def self.requires_payout_account?
      true
    end

    # {#pay!} creates a Stripe payout to the seller's bank.
    def self.sends_payouts?
      true
    end

    # Exactly one active Stripe account: a seller's connected account belongs
    # to one platform account, so with two the marketplace could not say which
    # one pays them.
    def self.available_for_store?(store)
      active_gateways(store).count == 1
    end

    # The store's active Stripe accounts.
    #
    # @return [ActiveRecord::Relation<SpreeStripe::Gateway>]
    def self.active_gateways(store)
      SpreeStripe::Gateway.active.where(store: store)
    end

    # The store's Stripe gateway — the Connect account that pays sellers.
    # While a store pays through Connect it runs exactly one Stripe account
    # (see {.available_for_store?}).
    #
    # @return [SpreeStripe::Gateway, nil]
    def self.gateway_for(store)
      active_gateways(store).first
    end

    # Stripe's own hosted onboarding, where the seller gives Stripe their
    # identity and bank details directly — so the marketplace never handles
    # them and inherits Stripe's checks rather than building its own.
    def onboarding_url(seller, refresh_url:, return_url:)
      gateway_for(seller.store).create_connect_account_link(
        seller: seller,
        refresh_url: refresh_url,
        return_url: return_url
      )
    rescue Stripe::StripeError => e
      # Core knows nothing about Stripe's exceptions, and a seller asking to
      # set up their payouts should be told what went wrong rather than shown
      # a crash. The provider contract speaks GatewayError.
      raise Spree::Core::GatewayError, e.message
    end

    # Asked of Stripe rather than read from `payouts_enabled_at`.
    #
    # That column is a cache of what a webhook last told us, and a webhook is
    # a thing that can fail to arrive — an endpoint not yet registered, a
    # delivery dropped, a local tunnel that was not running. A seller who has
    # finished onboarding then sits looking at a checklist that says they have
    # not, while Stripe has been ready to pay them for hours.
    #
    # The account is fetched once per instance either way, since answering why
    # a row is incomplete needs it too.
    def onboarded?(seller)
      account_id = seller.payout_account_reference(self.class)
      account = retrieve_account(seller, account_id)
      # Nothing can be sent to an account the platform cannot reach, whatever
      # a webhook last said about it — and while the stamp stands, transfers
      # keep being attempted and refused. Bound to the account that was asked
      # about, not whichever one is on file by the time the answer came back.
      if UNREACHABLE.equal?(account)
        self.class.record_payable(seller, account_id, false)
        return false
      end
      return seller.payouts_enabled? if account.nil?

      # What Stripe says, written down. The stamp is a cache of a webhook that
      # can fail to arrive in either direction — a seller left looking at an
      # unfinished checklist they have finished, or one still counted payable
      # after Stripe withdrew it. Recording the answer keeps the workflows
      # that gate money on the column honest without their asking.
      self.class.record_payable(seller, account.id, account.payouts_enabled)

      account.payouts_enabled
    end

    # Writes whether the seller can be paid, as Stripe said of +account_id+ —
    # but only while that is still the seller's account.
    #
    # The stamp admits the seller's *current* account to the transfer worker
    # and the settlement sweep. An answer about an account that has since been
    # replaced (see Gateway::Connect#create_connect_account_link) must not
    # reach it, in either direction: an old account's readiness must not make
    # an unverified replacement payable, and its refusal must not pause one
    # Stripe has just enabled. Checked under the seller's row lock, which the
    # replacement takes too.
    #
    # Whatever they earned while we believed they could not be paid is sent
    # the moment they become payable. The webhook normally notices; this
    # covers the case where it never arrived, which is otherwise money
    # sitting pending forever.
    #
    # @return [void]
    def self.record_payable(seller, account_id, payable)
      became_payable = false

      seller.with_lock do
        next if account_id.blank? || seller.payout_account_reference(self) != account_id

        stamp = payable ? (seller.payouts_enabled_at || Time.current) : nil
        next if seller.payouts_enabled_at == stamp

        became_payable = stamp.present?
        seller.update!(payouts_enabled_at: stamp)
      end

      Spree::SellerTransfers::ExecutePendingJob.perform_later(seller.id) if became_payable
    end

    # Which of the three things is true, read off the account itself.
    #
    # Stripe's `disabled_reason` is the account-level answer, and its values
    # divide cleanly: some mean the seller must do something, some mean Stripe
    # is looking and nobody can hurry it, and some mean Stripe has said no.
    # The per-field requirement list is deliberately not read — Stripe's own
    # guidance for Express is to send the seller back to hosted onboarding
    # rather than enumerate what it wants, since that flow already knows.
    def onboarding_state(seller)
      account = retrieve_account(seller)
      # The seller has to set up payouts again, and onboarding opens them a
      # fresh account (see Gateway::Connect#create_connect_account_link).
      return :action if UNREACHABLE.equal?(account)
      return nil if account.nil? || account.payouts_enabled

      reason = account.requirements&.disabled_reason.to_s
      return :rejected if reason.start_with?('rejected.') || reason == 'listed'
      return :pending if PENDING_REASONS.include?(reason)

      :action
    end

    # Stripe writes these itself, in English, and says so — shown as detail
    # beside translated copy, never instead of it. Only the failures have one:
    # a field simply not provided yet has no error and nothing to say.
    def onboarding_message(seller)
      account = retrieve_account(seller)
      return I18n.t('spree.stripe.errors.connected_account_unreachable') if UNREACHABLE.equal?(account)
      return nil if account.nil?

      Array(account.requirements&.errors).filter_map { |error| error[:reason] }.first
    end

    # Moves one seller's earning to their connected account.
    def transfer!(seller_transfer)
      # Nothing to move. A seller whose commission met their sale earns zero,
      # which is a true ledger row and an amount Stripe refuses — asking it to
      # would park the row and have the retry job ask again forever.
      return complete_without_sending(seller_transfer) if minor_units(seller_transfer).zero?

      seller = seller_transfer.seller
      gateway = gateway_for(seller.store)
      source_charge = source_charge_for(seller_transfer, gateway)
      destination = claim_destination(seller_transfer)

      transfer = Stripe::Transfer.create(
        {
          amount: minor_units(seller_transfer),
          currency: seller_transfer.currency.downcase,
          destination: destination,
          # Funds the transfer from the customer's own charge, so it settles
          # with that charge rather than out of the platform's balance.
          source_transaction: source_charge,
          # Stripe refuses a second group on a transfer drawn from a charge
          # that already carries one, and the intent is grouped at checkout.
          transfer_group: (transfer_group_for(seller_transfer) if source_charge.blank?),
          metadata: {
            spree_seller_transfer_id: seller_transfer.id,
            spree_order_number: seller_transfer.order.number
          },
          # What the seller's own account received. An account settles in its
          # own currency and Stripe converts on the way in, so the sale's
          # figure is not the payable one.
          expand: ['destination_payment.balance_transaction']
        }.compact,
        gateway.api_options.merge(idempotency_key: idempotency_key(seller_transfer))
      )

      seller_transfer.update!(
        { status: 'completed', reference: transfer.id }.merge(settlement_of(transfer))
      )
      seller_transfer
    rescue *AMBIGUOUS_ERRORS => e
      # As with a settlement: the transfer may have been made before the answer
      # was lost, so core parks the earning rather than offering it to the
      # retry job, which would send the same money again once Stripe has
      # forgotten the key.
      raise Spree::Core::AmbiguousGatewayError, e.message
    rescue Stripe::StripeError
      # A definite refusal: no money reached the account, so the earning
      # follows the seller wherever they are paid next, including a
      # replacement account.
      release_destination(seller_transfer) if destination
      raise
    end

    # The account an earning was last sent to, while its transfer is
    # retryable: in flight, or interrupted before Stripe answered.
    # Replacing that account must wait, because Stripe may have accepted
    # the transfer before the account became unreachable.
    #
    # @param seller_transfer [Spree::SellerTransfer]
    # @return [String, nil]
    def self.sending_to(seller_transfer)
      seller_transfer.metadata[SENDING_TO_KEY].presence
    end

    # Sends a settlement from the seller's connected account to their bank.
    #
    # Spree decides when — connected accounts are created on a manual schedule
    # precisely so Stripe is not also paying out on one of its own. Two clocks
    # on one relationship do not compose: honour both and a monthly seller
    # waits up to two months, honour neither and the operator's setting is a
    # decoration.
    #
    # Made as the connected account rather than as the platform, because the
    # money being moved is the seller's own balance. The payout stays pending
    # until `payout.paid` says it reached the bank — a settlement is a claim
    # about the outside world whoever makes it.
    def pay!(seller_payout)
      seller = seller_payout.seller
      gateway = gateway_for(seller.store)
      account_id = seller.payout_account_reference(self.class)
      raise Spree::Core::GatewayError, 'Seller holds no Stripe account' if account_id.blank?

      payout = Stripe::Payout.create(
        {
          amount: minor_units(seller_payout),
          currency: seller_payout.currency.downcase,
          metadata: { spree_seller_payout_id: seller_payout.id }
        },
        gateway.api_options.merge(stripe_account: account_id, idempotency_key: idempotency_key(seller_payout))
      )

      # Stored now rather than waiting for the webhook, so the confirmation
      # matches on Stripe's own id instead of guessing by amount.
      seller_payout.update!(reference: payout.id)
      seller_payout
    rescue *AMBIGUOUS_ERRORS => e
      # Nobody knows whether the money moved. The request may have reached
      # Stripe and created the payout before the answer was lost, so core must
      # not put these earnings back on the pile — the idempotency key stops a
      # retry only while Stripe keeps the record, which is a day, and sweeps
      # run on a merchant's schedule rather than inside one.
      raise Spree::Core::AmbiguousGatewayError, e.message
    end

    # What the seller's account can send today, in the currency asked for.
    #
    # A transfer is credited on fulfilment but funded by the customer's charge,
    # so the money reaches the seller's balance only when that charge settles.
    # Asking Stripe is the documented way to know the difference; a payout for
    # more than the available balance is refused outright.
    #
    # Zero when the account holds nothing in this currency — including a
    # cross-border seller whose account settles in its own currency and can
    # therefore never pay out what the ledger denominated the sale in.
    #
    # @return [BigDecimal]
    def available_payout(seller, currency)
      gateway = gateway_for(seller.store)
      account_id = seller.payout_account_reference(self.class)
      raise Spree::Core::GatewayError, 'Seller holds no Stripe account' if account_id.blank?

      balance = Stripe::Balance.retrieve({}, gateway.api_options.merge(stripe_account: account_id))
      wanted = currency.to_s.downcase
      minor = balance.available.select { |entry| entry.currency == wanted }.sum(&:amount)

      SpreeStripe::Units.from_stripe(minor, currency)
    rescue *AMBIGUOUS_ERRORS => e
      # The sweep must not read silence as "nothing to send" and settle a
      # smaller batch than the seller is owed, nor as "no limit" and ask for
      # everything again. Neither is knowable, so nothing is paid this period.
      raise Spree::Core::AmbiguousGatewayError, e.message
    end

    # Pulls a seller's share of a refund back from their connected account.
    #
    # Reverses the transfer that paid the earning, by the reversal's amount,
    # so the money returns to the platform that refunded the customer. A
    # seller who has already been paid out is left with a negative Stripe
    # balance, which their next earnings make up before anything more is paid
    # out to them.
    #
    # The reversal waits until its earning has reached Stripe: until then
    # there is no transfer to take from. It is left pending, and the
    # pending-transfers job asks again once the earning is sent.
    #
    # A retry first looks for a reversal an earlier attempt already made, so
    # the seller is never charged twice for one refund.
    def reverse!(seller_transfer)
      return complete_without_sending(seller_transfer) if minor_units(seller_transfer).zero?

      earning = seller_transfer.reversed_from
      raise Spree::Core::GatewayError, 'Reversal has no earning to take back from' if earning.nil?
      # Never sent, so nothing reached the seller's account.
      return complete_without_sending(seller_transfer) if earning.failed?
      return seller_transfer unless earning.completed?

      # Confirmed without a transfer to point at — settled by hand, say. Only
      # a person can say where that money is.
      if earning.reference.blank?
        raise Spree::Core::AmbiguousGatewayError, 'The earning has no Stripe transfer to reverse'
      end

      api_options = gateway_for(seller_transfer.seller.store).api_options
      reversal = made_reversal(earning, seller_transfer, api_options) || Stripe::Transfer.create_reversal(
        earning.reference,
        {
          amount: minor_units(seller_transfer),
          metadata: {
            spree_seller_transfer_id: seller_transfer.id,
            spree_order_number: seller_transfer.order.number
          }
        },
        api_options.merge(idempotency_key: idempotency_key(seller_transfer))
      )

      # The earning may have been sent after this row was written, and only
      # then learned the currency it settled in.
      seller_transfer.update!(
        { status: 'completed', reference: reversal.id }.merge(earning.reversal_settlement(seller_transfer.amount.abs))
      )
      seller_transfer
    rescue *AMBIGUOUS_ERRORS => e
      # The reversal may have been made before the answer was lost, so core
      # parks it rather than taking the money back twice.
      raise Spree::Core::AmbiguousGatewayError, e.message
    end

    private

    # What landed on the seller's account, read off the balance transaction of
    # the payment the transfer created there. Empty when Stripe did not expand
    # it, which leaves the ledger reading the earned figures rather than
    # inventing a settlement.
    #
    # @return [Hash]
    def settlement_of(transfer)
      balance_transaction = transfer.try(:destination_payment).try(:balance_transaction)
      return {} if balance_transaction.blank? || balance_transaction.try(:currency).blank?

      {
        settled_amount: SpreeStripe::Units.from_stripe(balance_transaction.amount, balance_transaction.currency),
        settled_currency: balance_transaction.currency.upcase
      }
    end

    # Reads the destination and records it on the earning in one step under
    # the seller's row lock, the lock an account replacement takes too. A
    # replacement that runs first is read here, and Stripe refuses a transfer
    # to the new, unverified account. One that runs after finds this
    # earning in flight to the old account and waits.
    #
    # Committed before the Stripe call, so no lock is held across it.
    def claim_destination(seller_transfer)
      seller_transfer.seller.with_lock do
        destination = seller_transfer.seller.payout_account_reference(self.class)
        seller_transfer.update!(metadata: seller_transfer.metadata.merge(SENDING_TO_KEY => destination))
        destination
      end
    end

    def release_destination(seller_transfer)
      seller_transfer.update!(metadata: seller_transfer.metadata.except(SENDING_TO_KEY))
    end

    def complete_without_sending(seller_transfer)
      seller_transfer.update!(status: 'completed')
      seller_transfer
    end

    # The reversal an earlier attempt made but never recorded — the row failed
    # to save, or the process stopped first. Found by the row it names, since
    # the idempotency key that would also stop a second one lasts only a day.
    #
    # A failed lookup moved no money, so it is a refusal the retry job can
    # repeat rather than an outcome nobody knows.
    def made_reversal(earning, seller_transfer, api_options)
      reversals = Stripe::Transfer.list_reversals(earning.reference, { limit: 100 }, api_options)
      reversals.auto_paging_each.find do |reversal|
        reversal.metadata['spree_seller_transfer_id'] == seller_transfer.id.to_s
      end
    rescue Stripe::StripeError => e
      raise Spree::Core::GatewayError, e.message
    end

    # Nil rather than raising: a checklist row asking why it is incomplete
    # must not take the page down because Stripe is unreachable.
    #
    # The answer is kept per instance, failures included. One checklist asks
    # three questions of the same account, and an account that cannot be
    # fetched would otherwise be asked for — and reported — three times.
    #
    # An account the platform can no longer reach answers {UNREACHABLE} and is
    # not reported: it is a state of the seller, shown to the operator on the
    # checklist, not a fault — and reporting it on every page that lists the
    # seller drowns the outages this report is for.
    def retrieve_account(seller, account_id = seller.payout_account_reference(self.class))
      return nil if account_id.blank?

      @retrieved_accounts ||= {}
      return @retrieved_accounts[account_id] if @retrieved_accounts.key?(account_id)

      @retrieved_accounts[account_id] = fetch_account(seller, account_id)
    end

    def fetch_account(seller, account_id)
      Stripe::Account.retrieve(account_id, gateway_for(seller.store).api_options)
    rescue Stripe::StripeError => e
      return UNREACHABLE if self.class.unreachable_account_error?(e)

      Rails.error.report(e, handled: true, context: { seller_id: seller.id }, source: 'spree_stripe')
      nil
    end

    def gateway_for(store)
      self.class.gateway_for(store) ||
        raise(Spree::Core::GatewayError, 'No active Stripe payment method on this store')
    end

    def minor_units(record)
      SpreeStripe::Units.to_stripe(record.amount.abs, record.currency, payout: true)
    end

    # Ties transfers paid from the platform balance to the checkout they
    # settle — a split checkout's sellers share their group's number.
    def transfer_group_for(seller_transfer)
      seller_transfer.order.order_group&.number || seller_transfer.order.number
    end

    # The charge that paid for this order, so Stripe can fund the transfer from
    # it. Only a charge the Connect account itself took: a transfer must be
    # made by the account holding the charge it draws on, and a seller's
    # connected account belongs to that one platform account. An order paid
    # without it — store credit, or a Stripe account since deactivated — is
    # funded from the platform balance instead.
    # Stripe funds a transfer from a *charge*, and `response_code` holds the
    # payment intent rather than the charge it produced — sending that would
    # fail every card-funded transfer on an id Stripe cannot use. The charge
    # is recorded on the payment when its session completes.
    def source_charge_for(seller_transfer, gateway)
      payment = seller_transfer.order.settlement_payments.valid.completed.includes(:payment_method).
                find { |candidate| same_stripe_account?(candidate.payment_method, gateway) }

      payment&.metadata&.dig('stripe_charge_id')
    end

    # A gateway record replaced by another for the same Stripe account still
    # took its charges on that account. A publishable key belongs to exactly
    # one account, so matching keys means the same account.
    def same_stripe_account?(payment_method, gateway)
      return true if payment_method == gateway
      return false unless payment_method.is_a?(SpreeStripe::Gateway)

      key = gateway.preferred_publishable_key
      key.present? && payment_method.preferred_publishable_key == key
    end
  end
end
