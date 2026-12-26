require 'spec_helper'

RSpec.describe SpreeStripe::Gateway::Connect do
  use_record_fixtures

  let(:store) { @default_store }
  let(:gateway) do
    SpreeStripe::Gateway.create!(
      name: 'Stripe 1',
      preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                     secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
      store: store
    )
  end
  let(:seller) do
    spree_sellers(:northwind).tap do |record|
      record.set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_seller')
    end
  end
  let(:headers) { { 'HTTP_STRIPE_SIGNATURE' => 'sig_test' } }
  let(:raw_body) { '{"id": "evt_test"}' }

  before { gateway.preferences = gateway.preferences.merge(connect_webhook_signing_secret: 'whsec_connect') }

  def stripe_event(type, object, account: nil)
    Stripe::StripeObject.construct_from({ type: type, account: account, data: { object: object } }.compact)
  end

  describe '#handle_payout_webhook' do
    context 'account.updated' do
      it 'lets a seller be paid once Stripe says the account can receive transfers' do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('account.updated', { id: 'acct_seller', payouts_enabled: true })
        )

        expect { gateway.handle_payout_webhook(raw_body, headers) }.
          to change { seller.reload.payouts_enabled_at }.from(nil)
      end

      # A seller whose documents expire stops being payable, and the ledger has
      # to stop crediting them rather than promise money nothing can send.
      it 'stops a seller being paid when Stripe withdraws the capability' do
        seller.update!(payouts_enabled_at: 2.days.ago)
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('account.updated', { id: 'acct_seller', payouts_enabled: false })
        )

        gateway.handle_payout_webhook(raw_body, headers)

        expect(seller.reload.payouts_enabled_at).to be_nil
      end

      it 'leaves an already-payable seller alone rather than restamping them' do
        stamped = 3.days.ago.round
        seller.update!(payouts_enabled_at: stamped)
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('account.updated', { id: 'acct_seller', payouts_enabled: true })
        )

        gateway.handle_payout_webhook(raw_body, headers)

        expect(seller.reload.payouts_enabled_at).to be_within(1.second).of(stamped)
      end

      it 'ignores an account belonging to no seller here' do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('account.updated', { id: 'acct_stranger', payouts_enabled: true })
        )

        expect { gateway.handle_payout_webhook(raw_body, headers) }.not_to raise_error
      end
    end

    context 'payout.paid' do
      let!(:payout) do
        Spree::SellerPayout.create!(
          amount: 20,
          provider: 'Spree::PayoutProvider::System',
          seller: seller,
          currency: 'USD',
          reference: 'po_1'
        )
      end

      it 'completes the settlement the seller was owed' do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('payout.paid', { id: 'po_1', currency: 'usd', amount: 2_000 }, account: 'acct_seller')
        )

        gateway.handle_payout_webhook(raw_body, headers)

        expect(payout.reload).to be_completed
        expect(payout.reference).to eq('po_1')
      end

      # Spree created the payout and stored Stripe's id for it, so an event
      # naming an id we hold nothing for is about somebody else's payout —
      # guessing which of ours it meant would complete the wrong one.
      it 'leaves settlements alone when it names an id we do not hold' do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('payout.paid', { id: 'po_elsewhere', currency: 'usd', amount: 2_000 }, account: 'acct_seller')
        )

        gateway.handle_payout_webhook(raw_body, headers)

        expect(payout.reload).to be_pending
      end

      # When the answer to the create call was lost, Stripe's id was never
      # stored — and that is the settlement most in need of this event, since
      # nothing else can say whether the money moved. Stripe echoes back the id
      # we sent, so the row is still identifiable.
      context 'when the settlement never recorded Stripe’s id' do
        let!(:unresolved) do
          Spree::SellerPayout.create!(
            amount: 20,
            provider: 'Spree::PayoutProvider::System',
            seller: seller,
            currency: 'USD',
            reference: nil,
            status: 'unresolved'
          )
        end

        before do
          allow(Stripe::Webhook).to receive(:construct_event).and_return(
            stripe_event(
              'payout.paid',
              { id: 'po_lost', currency: 'usd', amount: 2_000,
                metadata: { 'spree_seller_payout_id' => unresolved.id.to_s } },
              account: 'acct_seller'
            )
          )
        end

        it 'finds it by the id we sent and completes it' do
          gateway.handle_payout_webhook(raw_body, headers)

          expect(unresolved.reload).to be_completed
        end

        it 'writes down the id Stripe assigned it' do
          gateway.handle_payout_webhook(raw_body, headers)

          expect(unresolved.reload.reference).to eq('po_lost')
        end

        # The fallback exists for rows that never got an id. One that has a
        # different id is a different settlement, and matching it by metadata
        # would complete the wrong one.
        it 'leaves a settlement that already holds another id alone' do
          unresolved.update!(reference: 'po_other')

          gateway.handle_payout_webhook(raw_body, headers)

          expect(unresolved.reload).not_to be_completed
        end
      end
    end

    # The seller was moved to a new account after Spree paid them on the old
    # one; the old account is no longer on file.
    context 'for a payout made on an account the seller was moved off' do
      let!(:payout) do
        Spree::SellerPayout.create!(amount: 40, provider: 'Spree::PayoutProvider::System', seller: seller,
                                    currency: 'USD', reference: 'po_old', status: 'completed')
      end
      let!(:earning) do
        create_seller_transfer(status: 'completed', seller: seller, payout: payout, amount: 40,
                               order: spree_orders(:empty).tap { |order| order.update!(seller: seller) })
      end

      before { seller.set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_new') }

      def deliver(type, payout_id = 'po_old')
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event(type, { id: payout_id, currency: 'usd', amount: 4_000 }, account: 'acct_seller')
        )
        gateway.handle_payout_webhook(raw_body, headers)
      end

      # The bank returned it to the old account, which can no longer be paid
      # out of: releasing the earnings would pay them again from the new one.
      it 'parks a bank return for an operator, keeping its earnings claimed' do
        deliver('payout.failed')

        expect(payout.reload).to be_unresolved
        expect(earning.reload.payout_id).to eq(payout.id)
      end

      it 'confirms a payout still on its way' do
        payout.update!(status: 'processing')

        deliver('payout.paid')

        expect(payout.reload).to be_completed
      end

      # Stripe redelivers events; a paid that predates the return must not
      # settle it again.
      it 'keeps a returned payout parked when an earlier paid event is delivered again' do
        deliver('payout.failed')
        deliver('payout.paid')

        expect(payout.reload).to be_unresolved
        expect(earning.reload.payout_id).to eq(payout.id)
      end

      # The event found the seller while the old account was still theirs,
      # and the account was replaced before it acted.
      it 'parks a bank return when the account is replaced after the seller was found' do
        seller.set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_seller')
        allow(gateway).to receive(:seller_for_account).and_wrap_original do |original, account_id|
          original.call(account_id).tap do
            Spree::Seller.find(seller.id).set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_new')
          end
        end

        deliver('payout.failed')

        expect(payout.reload).to be_unresolved
        expect(earning.reload.payout_id).to eq(payout.id)
      end

      # Failed before the replacement: its earnings were released already.
      it 'leaves a payout whose failure was already processed alone' do
        payout.update!(status: 'failed')

        deliver('payout.failed')

        expect(payout.reload).to be_failed
      end

      it 'ignores a payout Spree never made' do
        expect { deliver('payout.failed', 'po_unknown') }.not_to(change { payout.reload.status })
      end

      it 'ignores a payout made for another store' do
        other_seller = spree_sellers(:lakeside).tap { |record| record.update_columns(store_id: spree_stores(:other).id) }
        Spree::SellerPayout.create!(amount: 40, provider: 'Spree::PayoutProvider::System', seller: other_seller,
                                    currency: 'USD', reference: 'po_other', status: 'completed')

        deliver('payout.failed', 'po_other')

        expect(Spree::SellerPayout.find_by(reference: 'po_other')).to be_completed
      end
    end

    context 'payout.failed' do
      let!(:payout) do
        Spree::SellerPayout.create!(
          amount: 20,
          provider: 'Spree::PayoutProvider::System',
          seller: seller,
          currency: 'USD',
          reference: 'po_1'
        )
      end

      before do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('payout.failed', { id: 'po_1', currency: 'usd', amount: 2_000 }, account: 'acct_seller')
        )
      end

      it 'marks the settlement failed so it is visible rather than silently stuck' do
        gateway.handle_payout_webhook(raw_body, headers)

        expect(payout.reload).to be_failed
      end

      # Left stamped to a failed settlement the earnings are unreachable: the
      # sweep only ever collects unstamped rows, while the balance still says
      # the seller is owed them.
      it 'releases the earnings so the next sweep is the retry' do
        create_seller_transfer(
          status: 'completed',
          seller: seller,
          payout: payout,
          amount: 40,
          order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
        )

        gateway.handle_payout_webhook(raw_body, headers)

        expect(seller.seller_transfers.unsettled.sum(:amount)).to eq(40)
      end

      # A bank can return a payout days after paying it — a closed account, a
      # rejected transfer — and Stripe says so with payout.failed. Ignoring it
      # because our books had already moved on leaves the ledger reporting a
      # seller settled while Stripe holds their earnings.
      context 'for a settlement already marked paid' do
        let!(:payout) do
          Spree::SellerPayout.create!(
            amount: 20,
            provider: 'Spree::PayoutProvider::System',
            seller: seller,
            currency: 'USD',
            reference: 'po_1',
            status: 'completed'
          )
        end

        it 'takes the settlement back' do
          gateway.handle_payout_webhook(raw_body, headers)

          expect(payout.reload).to be_failed
        end

        it 'owes the seller again, since the money is back in their balance' do
          create_seller_transfer(
            status: 'completed',
            seller: seller,
            payout: payout,
            amount: 40,
            order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
          )

          gateway.handle_payout_webhook(raw_body, headers)

          expect(seller.seller_transfers.unsettled.sum(:amount)).to eq(40)
          expect(seller.balance('USD')).to eq(40)
        end
      end

      # The settlement whose outcome was never known has been holding its
      # earnings precisely so nothing could send them twice. Stripe saying the
      # money did not move is the definite answer that frees them.
      context 'for a settlement nobody knew the outcome of' do
        let!(:payout) do
          Spree::SellerPayout.create!(
            amount: 20,
            provider: 'Spree::PayoutProvider::System',
            seller: seller,
            currency: 'USD',
            reference: 'po_1',
            status: 'unresolved'
          )
        end

        it 'releases the earnings it was holding' do
          create_seller_transfer(
            status: 'completed',
            seller: seller,
            payout: payout,
            amount: 40,
            order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
          )

          gateway.handle_payout_webhook(raw_body, headers)

          expect(seller.seller_transfers.unsettled.sum(:amount)).to eq(40)
        end
      end
    end

    # Stripe redelivers on any non-2xx or timeout. Without matching on its own
    # payout id, a second delivery would skip the settlement it already
    # completed and land on the next one still owed.
    context 'when payout.paid is delivered twice' do
      let!(:first) do
        Spree::SellerPayout.create!(
          provider: 'Spree::PayoutProvider::System',
          seller: seller,
          currency: 'USD',
          amount: 40,
          reference: 'po_1'
        )
      end
      let!(:second) do
        Spree::SellerPayout.create!(
          provider: 'Spree::PayoutProvider::System',
          seller: seller,
          currency: 'USD',
          amount: 40,
          reference: 'po_2'
        )
      end

      before do
        allow(Stripe::Webhook).to receive(:construct_event).and_return(
          stripe_event('payout.paid', { id: 'po_1', currency: 'usd', amount: 4_000 }, account: 'acct_seller')
        )
      end

      it 'leaves the settlement it did not name alone' do
        gateway.handle_payout_webhook(raw_body, headers)
        gateway.handle_payout_webhook(raw_body, headers)

        expect(first.reload).to be_completed
        expect(second.reload).to be_pending
      end
    end

    it 'refuses an unsigned report — it could otherwise mark a seller payable' do
      allow(Stripe::Webhook).to receive(:construct_event).
        and_raise(Stripe::SignatureVerificationError.new('bad', 'sig_test'))

      expect { gateway.handle_payout_webhook(raw_body, headers) }.
        to raise_error(Spree::PaymentMethod::WebhookSignatureError)
    end

    # The two endpoints carry different traffic signed with different secrets,
    # so a payment event verified against the payment secret must not verify
    # here.
    it 'verifies against the Connect secret rather than the payment one' do
      expect(Stripe::Webhook).to receive(:construct_event).with(raw_body, 'sig_test', 'whsec_connect').
        and_return(stripe_event('account.updated', { id: 'acct_seller', payouts_enabled: true }))

      gateway.handle_payout_webhook(raw_body, headers)
    end
  end

  describe '#create_connect_account_link' do
    it 'creates an Express account for a seller who has none, then links to onboarding' do
      seller = spree_sellers(:lakeside)
      allow(Stripe::Account).to receive(:create).and_return(Stripe::StripeObject.construct_from(id: 'acct_new'))
      allow(Stripe::AccountLink).to receive(:create).
        and_return(Stripe::StripeObject.construct_from(url: 'https://connect.stripe.com/setup/x'))

      url = gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

      expect(url).to eq('https://connect.stripe.com/setup/x')
      expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_new')
    end

    it 'reuses the account a seller already holds' do
      allow(Stripe::AccountLink).to receive(:create).
        and_return(Stripe::StripeObject.construct_from(url: 'https://connect.stripe.com/setup/y'))

      expect(Stripe::Account).not_to receive(:create)

      gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
    end

    # Deleted, revoked, or opened under the Stripe account the store used
    # before. Linking to it again would leave the seller unable ever to finish.
    context 'when the platform can no longer reach the account the seller holds' do
      let(:unreachable) do
        Stripe::PermissionError.new(
          "The provided key 'sk_test_***' does not have access to account 'acct_old' (or that account does not exist).",
          http_status: 403
        )
      end

      before do
        seller.set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_old')
        allow(Stripe::AccountLink).to receive(:create) do |params, _options|
          raise unreachable if params[:account] == 'acct_old'

          Stripe::StripeObject.construct_from(url: 'https://connect.stripe.com/setup/fresh')
        end
        allow(Stripe::Account).to receive(:create).and_return(Stripe::StripeObject.construct_from(id: 'acct_fresh'))
      end

      it 'opens a fresh account and links to its onboarding' do
        url = gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

        expect(url).to eq('https://connect.stripe.com/setup/fresh')
        expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_fresh')
      end

      # Stripe may still hold the answer that opened the old account.
      it 'cannot replay the account it replaces' do
        keys = []
        allow(Stripe::Account).to receive(:create) do |_params, options|
          keys << options[:idempotency_key]
          Stripe::StripeObject.construct_from(id: 'acct_fresh')
        end
        params = gateway.send(:connect_account_params, seller)

        gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

        expect(keys.first).not_to eq(gateway.send(:account_idempotency_key, seller, params))
      end

      # Nobody has verified the new account yet.
      it 'stops counting the seller payable until Stripe enables the new account' do
        seller.update!(payouts_enabled_at: 1.day.ago)

        gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

        expect(seller.reload.payouts_enabled_at).to be_nil
      end

      # Its balance and in-flight events belong to the old account; moving the
      # reference would settle them out of the new one and orphan the events.
      context 'when money is still tied to the old account' do
        let(:order) { spree_orders(:empty).tap { |order| order.update!(seller: seller, total: 100) } }

        it 'refuses while transferred earnings are not yet paid out' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'completed')

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError, I18n.t('spree.stripe.errors.connected_account_holds_money'))

          expect(Stripe::Account).not_to have_received(:create)
          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_old')
        end

        it 'refuses while a payout is still owed' do
          Spree::SellerPayout.create!(amount: 10, provider: 'Spree::PayoutProvider::System', seller: seller,
                                      currency: 'USD', status: 'processing')

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError)
        end

        # A transfer recorded while the new account was being opened.
        it 'refuses when money is recorded while the new account is opened' do
          allow(Stripe::Account).to receive(:create) do
            create_seller_transfer(seller: seller, order: order, amount: 10, status: 'completed')
            Stripe::StripeObject.construct_from(id: 'acct_fresh')
          end

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError)

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_old')
        end

        # Completed without anything being sent to Stripe.
        it 'replaces it when the only completed earning is zero' do
          create_seller_transfer(seller: seller, order: order, amount: 0, status: 'completed')

          gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_fresh')
        end

        # Stripe refused it outright, so nothing moved; it is retried to the
        # new account once that one is payable.
        it 'replaces it when a transfer was only refused' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'processing')

          gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_fresh')
        end

        # Stripe may have accepted it before the account became unreachable,
        # and its answer is not recorded yet.
        it 'refuses while a transfer to the old account is still in flight' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'pending',
                                 metadata: { SpreeStripe::PayoutProvider::SENDING_TO_KEY => 'acct_old' })

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError, I18n.t('spree.stripe.errors.connected_account_holds_money'))

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_old')
        end

        # A retry of a refused transfer keeps the row `processing` while it is sent.
        it 'refuses while a retried transfer to the old account is in flight' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'processing',
                                 metadata: { SpreeStripe::PayoutProvider::SENDING_TO_KEY => 'acct_old' })

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError)
        end

        it 'refuses when a transfer to the old account starts while the new account is opened' do
          allow(Stripe::Account).to receive(:create) do
            create_seller_transfer(seller: seller, order: order, amount: 10, status: 'pending',
                                   metadata: { SpreeStripe::PayoutProvider::SENDING_TO_KEY => 'acct_old' })
            Stripe::StripeObject.construct_from(id: 'acct_fresh')
          end

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError)

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_old')
        end

        # Never sent anywhere: it follows the seller to the new account.
        it 'replaces it when an earning was never sent' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'pending')

          gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_fresh')
        end

        it 'refuses while a transfer is unresolved' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'unresolved')

          expect do
            gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
          end.to raise_error(Spree::Core::GatewayError)
        end

        it 'replaces it when earnings are only waiting to be sent' do
          create_seller_transfer(seller: seller, order: order, amount: 10, status: 'pending')

          gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

          expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_fresh')
        end
      end

      # The faster request already replaced it, and the new account has since
      # been paid into: those earnings are not the old account's.
      it 'links to the account that already replaced it, whatever that account holds' do
        seller.set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_winner')
        order = spree_orders(:empty).tap { |record| record.update!(seller: seller, total: 100) }
        create_seller_transfer(seller: seller, order: order, amount: 10, status: 'completed')
        allow(Stripe::AccountLink).to receive(:create) do |params, _options|
          Stripe::StripeObject.construct_from(url: "https://connect.stripe.com/setup/#{params[:account]}")
        end

        url = gateway.send(:replace_unreachable_account, seller, 'acct_old')

        expect(url).to eq('acct_winner')
        expect(Stripe::Account).not_to have_received(:create)
      end

      # A caller holding a seller whose references were loaded before the
      # replacement must still see the account that is on file now.
      it 'reads the account on file, not one preloaded before the replacement' do
        stale = Spree::Seller.includes(:external_references).find(seller.id)
        stale.external_references.load
        Spree::Seller.find(seller.id).set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_winner')
        order = spree_orders(:empty).tap { |record| record.update!(seller: seller, total: 100) }
        create_seller_transfer(seller: seller, order: order, amount: 10, status: 'completed')

        expect(gateway.send(:replace_unreachable_account, stale, 'acct_old')).to eq('acct_winner')
        expect(Stripe::Account).not_to have_received(:create)
      end

      # Two clicks racing: the slower one must not overwrite the account the
      # seller may already be onboarding to.
      it 'links to the account that won when another request replaced it first' do
        allow(Stripe::Account).to receive(:create) do
          Spree::Seller.find(seller.id).set_payout_account_reference(SpreeStripe::PayoutProvider, 'acct_winner')
          Stripe::StripeObject.construct_from(id: 'acct_loser')
        end
        allow(Stripe::AccountLink).to receive(:create) do |params, _options|
          raise unreachable if params[:account] == 'acct_old'

          Stripe::StripeObject.construct_from(url: "https://connect.stripe.com/setup/#{params[:account]}")
        end

        url = gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')

        expect(url).to end_with('acct_winner')
        expect(seller.reload.payout_account_reference(SpreeStripe::PayoutProvider)).to eq('acct_winner')
      end
    end

    it 'does not replace the account on any other refusal' do
      allow(Stripe::AccountLink).to receive(:create).and_raise(Stripe::APIError.new('boom'))

      expect(Stripe::Account).not_to receive(:create)
      expect do
        gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
      end.to raise_error(Stripe::APIError)
    end

    # Stripe caches a refusal against the key for a day. A key that does not
    # move with what is being sent would replay yesterday's failure at a
    # seller who has since corrected the thing that caused it.
    describe 'the idempotency key' do
      let(:new_seller) do
        Spree::Seller.create!(
          name: 'Seller 1',
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store,
          contact_email: 'first@sparks.example'
        )
      end

      def keys_from_two_attempts
        keys = []
        allow(Stripe::Account).to receive(:create) do |_params, options|
          keys << options[:idempotency_key]
          raise Stripe::InvalidRequestError.new('bad email', 'email')
        end

        2.times do
          gateway.create_connect_account_link(seller: new_seller, refresh_url: 'https://s/r',
                                              return_url: 'https://s/d')
        rescue Stripe::StripeError, Spree::Core::GatewayError
          next
        end

        keys
      end

      it 'repeats for an identical request, so two clicks open one account' do
        expect(keys_from_two_attempts.uniq.size).to eq(1)
      end

      it 'moves once the seller corrects what the request carried' do
        first = keys_from_two_attempts.first
        new_seller.update!(contact_email: 'corrected@sparks.example')

        expect(keys_from_two_attempts.first).not_to eq(first)
      end
    end
  end

  describe 'the account a seller is onboarded to' do
    let(:new_seller) { spree_sellers(:lakeside) }

    before do
      allow(Stripe::AccountLink).to receive(:create).
        and_return(Stripe::StripeObject.construct_from(url: 'https://connect.stripe.com/setup/x'))
      allow(Stripe::Account).to receive(:create).and_return(Stripe::StripeObject.construct_from(id: 'acct_new'))
      store.update!(default_country_code: 'US')
    end

    def onboard(seller = new_seller)
      gateway.create_connect_account_link(seller: seller, refresh_url: 'https://s/r', return_url: 'https://s/d')
    end

    def french_address
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        company: 'Company',
        address1: '1 Lovely Street',
        city: 'Paris',
        country_code: 'FR',
        postal_code: '75001',
        phone: '555-555-0199'
      )
    end

    # Spree decides when a seller is settled, so Stripe must not also be paying
    # their balance out on a schedule of its own.
    it 'never pays out on a schedule of its own' do
      expect(Stripe::Account).to receive(:create).
        with(hash_including(settings: { payouts: { schedule: { interval: 'manual' } } }), anything).
        and_return(Stripe::StripeObject.construct_from(id: 'acct_new'))

      onboard
    end

    # Stripe would otherwise assume the platform's country, and a seller ends
    # up with an account no local bank can receive.
    it 'is created where the seller trades' do
      new_seller.update!(billing_address: french_address)

      expect(Stripe::Account).to receive(:create).
        with(hash_including(country: 'FR'), anything).
        and_return(Stripe::StripeObject.construct_from(id: 'acct_new'))

      onboard
    end

    it 'falls back to the marketplace’s own country' do
      expect(Stripe::Account).to receive(:create).
        with(hash_including(country: 'US'), anything).
        and_return(Stripe::StripeObject.construct_from(id: 'acct_new'))

      onboard
    end

    # Stripe grants `transfers` alone only under the recipient agreement, and
    # refuses that agreement for a seller in the platform's own country — so
    # the capability is asked for wherever the seller trades, even though the
    # marketplace charges on its own account and never uses it.
    it 'asks for card payments alongside transfers' do
      expect(Stripe::Account).to receive(:create) do |params, _options|
        expect(params[:capabilities]).to eq(transfers: { requested: true }, card_payments: { requested: true })
        Stripe::StripeObject.construct_from(id: 'acct_new')
      end

      onboard
    end

    it 'asks for it for a seller abroad too' do
      new_seller.update!(billing_address: french_address)

      expect(Stripe::Account).to receive(:create) do |params, _options|
        expect(params[:capabilities]).to eq(transfers: { requested: true }, card_payments: { requested: true })
        Stripe::StripeObject.construct_from(id: 'acct_new')
      end

      onboard
    end

    # Requesting `card_payments` settles it: that capability exists only under
    # the full agreement, which is also the only one that can receive the
    # cross-border payouts this gem makes. Naming it would add nothing.
    it 'states no service agreement' do
      new_seller.update!(billing_address: french_address)

      expect(Stripe::Account).to receive(:create) do |params, _options|
        expect(params).not_to have_key(:tos_acceptance)
        Stripe::StripeObject.construct_from(id: 'acct_new')
      end

      onboard
    end

    # Mutually exclusive with `controller`, and deprecated besides — sending
    # both is a 400 that stops any seller onboarding at all.
    it 'states the controller properties rather than an account type' do
      expect(Stripe::Account).to receive(:create) do |params, _options|
        expect(params).not_to have_key(:type)
        expect(params[:controller]).to include(stripe_dashboard: { type: 'express' })
        Stripe::StripeObject.construct_from(id: 'acct_new')
      end

      onboard
    end
  end

  describe '#connect_webhook_url' do
    it 'is its own endpoint, separate from the payment one' do
      expect(gateway.connect_webhook_url).to end_with("/api/v3/webhooks/payouts/#{gateway.prefixed_id}")
      expect(gateway.connect_webhook_url).not_to eq(gateway.webhook_url)
    end

    it 'is an absolute url when the store url is a bare host' do
      gateway.store.update!(url: 'shop.example.com')

      expect(URI.parse(gateway.connect_webhook_url).scheme).to be_present
    end
  end
end
