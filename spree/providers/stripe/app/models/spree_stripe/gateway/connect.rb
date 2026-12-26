module SpreeStripe
  class Gateway < ::Spree::Gateway
    # The marketplace half of the gateway: paying sellers out of the account
    # that charged their customers.
    #
    # This lives on the gateway rather than in settings of its own because it
    # is the same Stripe account either way. A marketplace pays sellers from
    # the money it took, and a transfer signed with a different key than the
    # charge cannot name that charge as its funding source — so a second copy
    # of the credentials could only ever drift out of agreement with the first.
    #
    # It does need a **second webhook endpoint**, though, and that is not a
    # detail. Stripe scopes events by where they originate: the marketplace's
    # own charges on one subscription, everything happening inside a seller's
    # connected account on another, each with its own signing secret. Adding
    # the seller events to the payment endpoint would not widen it — it would
    # switch it over, and the payment webhooks would stop arriving.
    module Connect
      extend ActiveSupport::Concern

      # `account.updated` — onboarding is finished when Stripe says the account
      # can receive transfers, which may be days after the seller stops typing.
      # `payout.*` — Stripe settling a connected account's balance to its bank,
      # which is what completes a payout here.
      CONNECT_EVENTS = %w[
        account.updated
        payout.paid
        payout.failed
      ].freeze

      included do
        # As with the payment endpoint's pair: Spree registers the endpoint and
        # stores what Stripe hands back.
        preference :connect_webhook_signing_secret, :password, internal: true
        preference :connect_webhook_endpoint_id, :string, internal: true

        after_commit :create_connect_webhook_endpoint_async, on: %i[create update]
      end

      # Verifies and acts on one Connect event.
      #
      # @param raw_body [String]
      # @param headers [Hash]
      # @raise [Spree::PaymentMethod::WebhookSignatureError]
      def handle_payout_webhook(raw_body, headers)
        event = verify_connect_webhook_signature(raw_body, headers)

        case event.type
        when 'account.updated' then handle_account_updated(event)
        when 'payout.paid' then handle_payout(event, 'paid')
        when 'payout.failed' then handle_payout(event, 'failed')
        end
      end

      # Gives a seller a Stripe Express account and a link to finish setting it
      # up. Express is the right shape for a marketplace: Stripe collects
      # identity and bank details on its own pages, so the marketplace never
      # handles them and inherits Stripe's checks rather than building its own.
      #
      # The link is minted per call rather than stored — Stripe's onboarding
      # links are single-use and short-lived by design.
      #
      # @param seller [Spree::Seller]
      # @param refresh_url [String] where Stripe sends a seller whose link expired
      # @param return_url [String] where Stripe sends them when they finish
      # @return [String] the onboarding URL
      def create_connect_account_link(seller:, refresh_url:, return_url:)
        # A marketplace usually connects Stripe long before it has any sellers,
        # and the endpoint is registered when the gateway is saved — so by the
        # time the first seller onboards there may be nothing listening, and
        # the `account.updated` that says they can be paid never arrives.
        # Asked for here because this is the moment it starts to matter.
        ensure_connect_webhook_endpoint


        account_id = payout_account_for(seller) || open_connect_account(seller)

        begin
          account_link_url(account_id, refresh_url, return_url)
        rescue Stripe::StripeError => e
          raise unless SpreeStripe::PayoutProvider.unreachable_account_error?(e)

          # The account on file is one this platform can no longer reach —
          # deleted, revoked, or opened under a Stripe account the store has
          # since replaced. Nothing can be paid into it, so linking to it
          # again would leave the seller unable ever to finish onboarding.
          # They start over on an account this platform owns.
          account_link_url(replace_unreachable_account(seller, account_id), refresh_url, return_url)
        end
      end

      # Where Stripe sends events originating in sellers' connected accounts.
      # @return [String, nil]
      def connect_webhook_url
        return nil unless store

        "#{store.formatted_url_or_custom_domain}/api/v3/webhooks/payouts/#{prefixed_id}"
      end

      def create_connect_webhook_endpoint
        SpreeStripe::CreateGatewayWebhooks.new.call(payment_method: self, connect: true)
      end

      private

      def open_connect_account(seller)
        create_connect_account(seller).tap do |created|
          seller.set_payout_account_reference(SpreeStripe::PayoutProvider, created)
        end
      end

      # Moves the seller onto a fresh account in place of one this platform
      # can no longer reach.
      #
      # Refused while any of the seller's money is tied to the old account.
      # Earnings already transferred there sit in its balance, and a transfer
      # or payout still in flight is confirmed by events that name it. Once
      # the reference moves, the sweep would settle those earnings out of the
      # new account's balance and those events would find no seller — so the
      # operator reconciles them with Stripe first.
      #
      # The swap happens under the seller's row lock, only if the account
      # being replaced is still the current one, and clears the payable stamp
      # with it: the new account has been verified by nobody. A request that
      # lost a race to replace it links to the account that won.
      #
      # @return [String] the account the seller should be onboarded to
      def replace_unreachable_account(seller, unreachable_id)
        # Another request may already have replaced it — and the new account
        # may already hold earnings, which are not the old account's. Read
        # under the lock, which also reloads the seller, so neither a stale
        # association nor a replacement in between can be mistaken for money
        # on the old account.
        current, holds_money = seller.with_lock do
          on_file = payout_account_for(seller)
          [on_file, on_file == unreachable_id && holds_money_on_account?(seller, unreachable_id)]
        end
        return current unless current == unreachable_id

        raise Spree::Core::GatewayError, I18n.t('spree.stripe.errors.connected_account_holds_money') if holds_money

        created = create_connect_account(seller, replacing: unreachable_id)

        seller.with_lock do
          current = payout_account_for(seller)

          # Asked again under the lock: a transfer or payout may have been
          # recorded while the new account was being opened. The account
          # opened for nothing is never linked, so the seller cannot reach it.
          if current == unreachable_id && holds_money_on_account?(seller, unreachable_id)
            raise Spree::Core::GatewayError, I18n.t('spree.stripe.errors.connected_account_holds_money')
          end

          if current == unreachable_id
            seller.set_payout_account_reference(SpreeStripe::PayoutProvider, created)
            seller.update!(payouts_enabled_at: nil)
            created
          else
            current
          end
        end
      end

      # Transferred but not yet paid out, sent to this account with no answer
      # yet, sent with an answer nobody received, or a payout Stripe has not
      # confirmed.
      #
      # A zero earning is completed without sending anything (see
      # PayoutProvider#transfer!), and a transfer Stripe refused outright,
      # likely by this very account, drops its destination. Neither holds
      # money, and both follow the seller to the new account. An earning
      # still recorded as sending to this account does: Stripe may have
      # accepted it before the account became unreachable, and the answer
      # has not been recorded yet.
      def holds_money_on_account?(seller, account_id)
        seller.seller_transfers.unsettled.where.not(amount: 0).exists? ||
          seller.seller_transfers.with_status('unresolved').exists? ||
          sending_to_account?(seller, account_id) ||
          seller.seller_payouts.with_status('pending', 'processing', 'unresolved').exists?
      end

      # Read in Ruby rather than queried, so it does not depend on the
      # database's JSON support. A seller has few retryable earnings.
      def sending_to_account?(seller, account_id)
        seller.seller_transfers.earnings.retryable.any? do |transfer|
          SpreeStripe::PayoutProvider.sending_to(transfer) == account_id
        end
      end

      def account_link_url(account_id, refresh_url, return_url)
        Stripe::AccountLink.create(
          {
            account: account_id,
            refresh_url: refresh_url,
            return_url: return_url,
            type: 'account_onboarding'
          },
          api_options
        ).url
      end

      def create_connect_account(seller, replacing: nil)
        params = connect_account_params(seller)

        Stripe::Account.create(
          params,
          api_options.merge(idempotency_key: account_idempotency_key(seller, params, replacing: replacing))
        ).id
      end

      def connect_account_params(seller)
        country_code = seller_country_code(seller)

        params = {
          country: country_code,
          email: seller.contact_email,
          business_profile: { name: seller.name },
          # What kind of account this is, stated as the three things that
          # actually differ rather than as a preset: the platform pays Stripe's
          # fees and owns the dispute relationship, which is what makes this a
          # marketplace rather than a referral, and the seller gets Stripe's
          # own hosted dashboard.
          #
          # Deliberately no `type: 'express'` beside it. The two are mutually
          # exclusive — Stripe refuses a request carrying both — and `type` is
          # deprecated in favour of stating the properties. One consequence
          # worth knowing: the account reads back as `type: "none"`, so nothing
          # may branch on that field.
          #
          # `requirement_collection` is left unset, which defaults to `stripe`
          # — Stripe collects what it needs through its hosted onboarding, and
          # `application` is not even allowed alongside an Express dashboard.
          controller: {
            fees: { payer: 'application' },
            losses: { payments: 'application' },
            stripe_dashboard: { type: 'express' }
          },
          # `card_payments` is never exercised — the marketplace charges on its
          # own account and only transfers onwards — but Stripe will not grant
          # `transfers` alone outside the recipient agreement, and refuses
          # that agreement for a seller in the platform's own country. Abroad
          # it would be allowed, and is still wrong: a recipient account
          # cannot receive the cross-border payouts this gem then makes.
          capabilities: { transfers: { requested: true }, card_payments: { requested: true } },
          # Spree decides when a seller is settled, so Stripe must not also be
          # paying their balance out on a schedule of its own — two clocks on
          # one relationship, and the seller's own setting would be the one
          # that did nothing.
          settings: { payouts: { schedule: { interval: 'manual' } } },
          metadata: { spree_seller_id: seller.id }
        }

        params
      end

      # Identifies one request, not the seller.
      #
      # Two clicks a second apart must not open two Connect accounts, which is
      # what an idempotency key is for. But Stripe caches a failed response
      # against the key for a day, and refuses a retry whose parameters have
      # changed — so a key that never moves means a seller who hit a bad
      # request stays broken until tomorrow, and sees a confusing complaint
      # about mismatched parameters rather than the real problem.
      #
      # Keying on the parameters themselves gets both: the identical request
      # is deduplicated, while a corrected one — a fixed country, an email the
      # seller has since filled in — is a different request and gets a fresh
      # attempt rather than yesterday's cached failure.
      # A replacement names the account it replaces, so the key cannot replay
      # the very account it is replacing when Stripe still holds that answer.
      def account_idempotency_key(seller, params, replacing: nil)
        digest = Digest::SHA256.hexdigest((replacing ? [params, replacing] : params).to_json)

        "spree-seller-#{seller.prefixed_id}-#{digest[0, 32]}"
      end

      # Where the seller trades, which decides what currency and bank details
      # their account can hold. Falls back to the marketplace's own country —
      # Stripe would otherwise assume it anyway, and assuming it silently is
      # how a seller ends up with an account no local bank can receive.
      #
      # No service agreement is sent with it. A seller abroad needs the
      # recipient agreement only under Stripe's Global payouts product;
      # marketplaces on Connect's own cross-border payouts need the standard
      # one, and sending recipient there would wrongly bar the seller from
      # taking card payments. Which product a marketplace is on cannot be read
      # off a country code, so core sends neither and lets Stripe apply the
      # right default.
      def seller_country_code(seller)
        seller.billing_address&.country_code.presence || store.default_country_code
      end

      # Whether Stripe will let this seller be paid. It can go back to false —
      # a seller whose documents expire stops being payable, and the ledger
      # must stop crediting them rather than promise money nothing can send.
      def handle_account_updated(event)
        account = event.data.object
        seller = seller_for_account(account.id)
        return if seller.nil?

        # Anything they earned while unverified is owed and still pending, and
        # this sends it the moment it can finally go. Bound to the account the
        # event names, so it cannot land on a replacement made meanwhile.
        SpreeStripe::PayoutProvider.record_payable(seller, account.id, account.payouts_enabled)
      end

      # Stripe's payout belongs to a connected account rather than to one of
      # our settlements, so the seller is found by the account the event names.
      #
      # Matching the settlement is by Stripe's own id first. Stripe redelivers
      # a webhook on any non-2xx or timeout, and without that match a second
      # delivery would skip the settlement it already completed and land on the
      # next one still owed — marking an unrelated payout paid.
      #
      # The route is chosen under the seller's row lock, which a replacement
      # takes too: an event that found the seller just before their account
      # was replaced must not then release earnings as if the account were
      # still theirs.
      def handle_payout(event, status)
        object = event.data.object
        seller = seller_for_account(event.account)
        return handle_replaced_account_payout(object, status) if seller.nil?

        seller.with_lock do
          if payout_account_for(seller) == event.account
            apply_current_account_payout(seller, object, status)
          else
            handle_replaced_account_payout(object, status)
          end
        end
      end

      def apply_current_account_payout(seller, object, status)
        payout = find_payout(seller, object)
        return if payout.nil?

        payout.with_lock do
          if status == 'paid'
            # A redelivery of a settlement already completed changes nothing.
            next if payout.completed?

            Spree.seller_payout_complete_workflow.call(seller_payout: payout, reference: object.id)
          else
            # Answered even on a completed settlement. A bank can return a
            # payout days after it was paid, and the money is back in the
            # seller's balance whether or not our books had moved on — left
            # alone, the ledger reports a seller settled while Stripe still
            # holds their earnings. Failing it releases them for the next
            # sweep to send again.
            payout.fail!
          end
        end
      end

      # A payout made on an account the seller has since been moved off (see
      # #replace_unreachable_account). That account is no longer on file, so
      # its events name nobody — but Spree stored Stripe's payout id when it
      # made the payout, and the signed event repeats it. Matched by that id
      # alone, among this store's sellers.
      #
      # Paid confirms it as usual. A failure is parked rather than failed: the
      # money went back to the old account's balance, which this platform can
      # no longer pay out of, and releasing the earnings would have the next
      # sweep pay them again from the new account. An operator reconciles it
      # with Stripe; the earnings stay claimed until they do.
      def handle_replaced_account_payout(object, status)
        payout = Spree::SellerPayout.joins(:seller).
                 where(Spree::Seller.table_name => { store_id: store&.id }).
                 find_by(reference: object.id)
        return if payout.nil?

        # Under the payout's row lock, so a paid and a failed delivery racing
        # each other cannot both pass their checks: the second sees what the
        # first wrote.
        payout.with_lock do
          if status == 'paid'
            # Only a payout still owed. A parked one may be a bank return this
            # paid event predates, delivered again; the old account cannot be
            # asked which came last, so the operator decides.
            next unless payout.pending? || payout.processing?

            Spree.seller_payout_complete_workflow.call(seller_payout: payout, reference: object.id)
          else
            # A failure already processed released its earnings, which may
            # have been settled again since; reopening it would park nothing.
            payout.unresolve! unless payout.unresolved? || payout.failed?
          end
        end
      end

      # Which seller Stripe is talking about. A uniquely indexed read of the
      # account reference, scoped to this store's own sellers.
      #
      # Filed under this gem's own key rather than the store's configured
      # payout provider: Stripe issued the account, so Stripe is what it
      # belongs to, and a store still settling by hand must still be able to
      # onboard sellers to Connect.
      def seller_for_account(account_id)
        return if account_id.blank?

        Spree::Seller.with_payout_account(store, SpreeStripe::PayoutProvider, account_id).first
      end

      # @return [String, nil] the Connect account this seller already holds
      def payout_account_for(seller)
        seller.payout_account_reference(SpreeStripe::PayoutProvider)
      end

      # By Stripe's own id alone. Spree creates the payout, so it stored that
      # id when it did — an event naming an id we hold no settlement for is
      # about a payout somebody made outside Spree, and guessing which of our
      # settlements it meant would complete the wrong one.
      # By Stripe's id first, then by the one we sent with the request.
      #
      # The reference is normally stored the moment the payout is created, but
      # not when the answer to that call was lost — which is exactly the case
      # that most needs the webhook, since nothing else will tell the operator
      # whether the money moved. Stripe echoes our metadata back, so the id we
      # sent identifies the row when the id it assigned is not on file.
      def find_payout(seller, object)
        by_reference = seller.seller_payouts.find_by(reference: object.id)
        return by_reference if by_reference

        # A Stripe object raises for a key it does not carry rather than
        # answering nil, and an older payout has no metadata at all.
        return nil unless object.respond_to?(:metadata)

        payout_id = object.metadata['spree_seller_payout_id']
        return nil if payout_id.blank?

        seller.seller_payouts.find_by(id: payout_id, reference: nil)
      end

      def verify_connect_webhook_signature(raw_body, headers)
        signature = headers['HTTP_STRIPE_SIGNATURE']

        connect_webhook_signing_secrets.each do |secret|
          return Stripe::Webhook.construct_event(raw_body, signature, secret)
        rescue Stripe::SignatureVerificationError
          next
        rescue JSON::ParserError
          raise Spree::PaymentMethod::WebhookSignatureError, 'Malformed webhook payload'
        end

        raise Spree::PaymentMethod::WebhookSignatureError, 'Invalid webhook signature'
      end

      # Development only, matching the payment endpoint: the Stripe CLI signs
      # forwarded events with its own secret rather than the endpoint's.
      def connect_webhook_signing_secrets
        secrets = [preferred_connect_webhook_signing_secret]
        secrets << ENV['STRIPE_CONNECT_SIGNING_SECRET'] if Rails.env.development?
        secrets.select(&:present?)
      end

      # The stored secret is the loop guard, as on the payment endpoint —
      # registration writes it back through `update!`, which re-runs this.
      #
      # Deliberately not gated on the store having sellers. The ordinary setup
      # order is to connect Stripe first and invite sellers afterwards, and
      # nothing about creating a seller saves the gateway — so that guard meant
      # the endpoint was never registered at all, and `account.updated` never
      # arrived to say who could be paid.
      def ensure_connect_webhook_endpoint
        return if preferred_connect_webhook_signing_secret.present?

        SpreeStripe::CreateWebhookEndpointJob.perform_later(id, connect: true)
      end

      def create_connect_webhook_endpoint_async
        return if only_webhook_registration_changed?
        return if preferred_connect_webhook_signing_secret.present? && !stripe_secret_key_changed?

        SpreeStripe::CreateWebhookEndpointJob.perform_later(id, connect: true)
      end
    end
  end
end
