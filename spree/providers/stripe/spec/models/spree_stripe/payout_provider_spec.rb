require 'spec_helper'

RSpec.describe SpreeStripe::PayoutProvider do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:gateway) do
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
  let(:order) { spree_orders(:empty).tap { |order| order.update!(seller: seller, total: 100) } }
  let(:seller_transfer) { create_seller_transfer(seller: seller, order: order, amount: 42.5) }

  before do
    allow(Stripe::Transfer).to receive(:create).and_return(Stripe::StripeObject.construct_from(id: 'tr_1'))
  end

  def unreachable_account_error
    Stripe::PermissionError.new(
      "The provided key 'sk_test_***' does not have access to account 'acct_seller' (or that account does not " \
      'exist). Application access may have been revoked.',
      http_status: 403
    )
  end

  describe '#transfer!' do
    it 'sends the seller their earning and records what Stripe called it' do
      described_class.new.transfer!(seller_transfer)

      expect(seller_transfer.reload).to be_completed
      expect(seller_transfer.reference).to eq('tr_1')
    end

    # An account replacement checks for it under the same lock.
    it 'records the account it sends to before calling Stripe' do
      expect(Stripe::Transfer).to receive(:create) do |payload, _options|
        expect(described_class.sending_to(seller_transfer.reload)).to eq(payload[:destination])
        Stripe::StripeObject.construct_from(id: 'tr_1')
      end

      described_class.new.transfer!(seller_transfer)

      expect(described_class.sending_to(seller_transfer.reload)).to eq('acct_seller')
    end

    it 'sends to the account on file when it reads the destination' do
      seller.set_payout_account_reference(described_class, 'acct_replacement')

      expect(Stripe::Transfer).to receive(:create).
        with(hash_including(destination: 'acct_replacement'), anything).
        and_return(Stripe::StripeObject.construct_from(id: 'tr_1'))

      described_class.new.transfer!(seller_transfer)
    end

    # Nothing reached the account, so the earning may follow the seller to a
    # replacement account.
    it 'forgets the destination when Stripe refuses the transfer' do
      allow(Stripe::Transfer).to receive(:create).and_raise(unreachable_account_error)

      expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Stripe::PermissionError)

      expect(described_class.sending_to(seller_transfer.reload)).to be_nil
    end

    # Stripe may have accepted it, so a replacement must keep waiting.
    it 'keeps the destination when the answer is lost' do
      allow(Stripe::Transfer).to receive(:create).and_raise(Stripe::APIConnectionError.new('timeout'))

      expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Spree::Core::AmbiguousGatewayError)

      expect(described_class.sending_to(seller_transfer.reload)).to eq('acct_seller')
    end

    it 'sends whole minor units, so a divided charge still adds up' do
      expect(Stripe::Transfer).to receive(:create).
        with(hash_including(amount: 4250, currency: 'usd', destination: 'acct_seller'), anything).
        and_return(Stripe::StripeObject.construct_from(id: 'tr_1'))

      described_class.new.transfer!(seller_transfer)
    end

    # "You cannot use `transfer_group` if the `source_transaction` already has
    # one set" — which refused every split checkout's transfers.
    context 'when the customer\'s own charge funds it' do
      let(:payment) do
        create_payment(
          response_code: 'BGS-1',
          order: order,
          payment_method: gateway,
          amount: order.total,
          status: 'completed',
          metadata: { 'stripe_charge_id' => 'ch_1' }
        )
      end

      before { payment }

      # A transfer must be made by the account holding the charge it draws on,
      # and a seller's connected account belongs to the Connect account.
      it 'funds from the platform balance when another account took the charge' do
        other_account = SpreeStripe::Gateway.create!(
          store: store,
          name: 'Stripe EU',
          active: false,
          preferences: { publishable_key: 'pk_test_eu', secret_key: 'sk_test_eu' }
        )
        payment.update_columns(payment_method_id: other_account.id)

        expect(Stripe::Transfer).to receive(:create) do |payload, options|
          expect(payload).not_to have_key(:source_transaction)
          expect(options).to include(api_key: gateway.preferred_secret_key)
          Stripe::StripeObject.construct_from(id: 'tr_1')
        end

        described_class.new.transfer!(seller_transfer)
      end

      it 'draws on a charge an earlier gateway record took on the same account' do
        earlier = SpreeStripe::Gateway.create!(
          store: store,
          name: 'Stripe (old)',
          active: false,
          preferences: { publishable_key: gateway.preferred_publishable_key,
                         secret_key: gateway.preferred_secret_key }
        )
        payment.update_columns(payment_method_id: earlier.id)

        expect(Stripe::Transfer).to receive(:create) do |payload, _options|
          expect(payload[:source_transaction]).to eq('ch_1')
          Stripe::StripeObject.construct_from(id: 'tr_1')
        end

        described_class.new.transfer!(seller_transfer)
      end

      it 'draws on the charge and leaves its group alone' do
        expect(Stripe::Transfer).to receive(:create) do |payload, _options|
          expect(payload[:source_transaction]).to eq('ch_1')
          expect(payload).not_to have_key(:transfer_group)
          Stripe::StripeObject.construct_from(id: 'tr_1')
        end

        described_class.new.transfer!(seller_transfer)
      end
    end

    # Nothing else ties these together, so the group is worth naming.
    context 'when it is paid out of the platform balance' do
      it 'names the order it settles' do
        expect(Stripe::Transfer).to receive(:create) do |payload, _options|
          expect(payload).not_to have_key(:source_transaction)
          expect(payload[:transfer_group]).to eq(order.number)
          Stripe::StripeObject.construct_from(id: 'tr_1')
        end

        described_class.new.transfer!(seller_transfer)
      end

      # A split checkout's sellers each get their own transfer, and the group's
      # number is what reads them back as one basket.
      it 'names the whole checkout when the order was placed alongside others' do
        group = Spree::OrderGroup.create!(
          customer: spree_customers(:jane),
          currency: 'USD',
          email: 'buyer@example.com',
          store: store
        )
        order.update!(order_group: group)

        expect(Stripe::Transfer).to receive(:create) do |payload, _options|
          expect(payload[:transfer_group]).to eq(group.number)
          expect(payload[:transfer_group]).not_to eq(order.number)
          Stripe::StripeObject.construct_from(id: 'tr_1')
        end

        described_class.new.transfer!(seller_transfer)
      end
    end

    # A retry after a timeout must find the movement it already made rather
    # than making a second one.
    it 'carries an idempotency key derived from the ledger row' do
      expect(Stripe::Transfer).to receive(:create).
        with(anything, hash_including(:idempotency_key)).
        and_return(Stripe::StripeObject.construct_from(id: 'tr_1'))

      described_class.new.transfer!(seller_transfer)
    end

    # A seller whose commission met their sale earns nothing. The row is
    # true, and Stripe refuses the amount — asking it would park the row and
    # have the retry job ask again forever.
    it 'sends nothing when there is nothing to send' do
      nothing = create_seller_transfer(
        seller: seller,
        amount: 0,
        order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
      )

      expect(Stripe::Transfer).not_to receive(:create)

      described_class.new.transfer!(nothing)

      expect(nothing.reload).to be_completed
    end

    it 'refuses when the store has no Stripe payment method to pay from' do
      gateway.update!(active: false)

      expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Spree::Core::GatewayError)
    end

    # Core parks an earning it cannot account for so nothing retries it, but
    # it can only do that if the provider says which kind of failure this was.
    context 'when the answer is lost on the way back' do
      [
        [Stripe::APIConnectionError, 'timed out'],
        [Stripe::APIError, 'internal error'],
        [Stripe::IdempotencyError, 'key reused']
      ].each do |error_class, message|
        it "reports #{error_class} as an outcome nobody knows" do
          allow(Stripe::Transfer).to receive(:create).and_raise(error_class, message)

          expect { described_class.new.transfer!(seller_transfer) }.
            to raise_error(Spree::Core::AmbiguousGatewayError)
        end
      end
    end

    # A refusal is definite: the money did not move, and the earning is owed.
    it 'lets an outright refusal through as itself' do
      allow(Stripe::Transfer).to receive(:create).
        and_raise(Stripe::InvalidRequestError.new('no such destination', 'destination'))

      expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Stripe::InvalidRequestError)
    end
  end

  # An account settles in its own currency and Stripe converts on the way in, so
  # what the ledger owes and what the account can send are different figures.
  describe 'what the seller actually received' do
    def transfer_settling(minor, currency)
      Stripe::StripeObject.construct_from(
        id: 'tr_1',
        destination_payment: { balance_transaction: { amount: minor, currency: currency } }
      )
    end

    it 'records the converted figure the account received' do
      allow(Stripe::Transfer).to receive(:create).and_return(transfer_settling(5_160, 'gbp'))

      described_class.new.transfer!(seller_transfer)

      expect(seller_transfer.reload.settled_amount).to eq(51.60)
      expect(seller_transfer.settled_currency).to eq('GBP')
    end

    it 'asks Stripe for it, since the transfer alone does not say' do
      expect(Stripe::Transfer).to receive(:create).
        with(hash_including(expand: ['destination_payment.balance_transaction']), anything).
        and_return(transfer_settling(4_250, 'usd'))

      described_class.new.transfer!(seller_transfer)
    end

    it 'records a same-currency settlement too, so nothing has to be inferred' do
      allow(Stripe::Transfer).to receive(:create).and_return(transfer_settling(4_250, 'usd'))

      described_class.new.transfer!(seller_transfer)

      expect(seller_transfer.reload.settled_currency).to eq('USD')
      expect(seller_transfer).not_to be_converted
    end

    # Better to leave the sale's own figures standing than to invent a
    # settlement Stripe never reported.
    it 'leaves the sale figures standing when Stripe did not say' do
      allow(Stripe::Transfer).to receive(:create).and_return(Stripe::StripeObject.construct_from(id: 'tr_1'))

      described_class.new.transfer!(seller_transfer)

      expect(seller_transfer.reload.settled_amount).to eq(seller_transfer.amount)
      expect(seller_transfer.settled_currency).to eq('USD')
    end
  end

  describe '#reverse!' do
    let(:earning) do
      create_seller_transfer(status: 'completed', seller: seller, order: order, amount: 42.5, reference: 'tr_1')
    end
    let(:reversal) do
      create_seller_transfer(
        kind: 'refund_reversal',
        seller: seller,
        order: order,
        reversed_from: earning,
        amount: -10.25
      )
    end

    let(:reversals_made) { [] }

    before do
      allow(Stripe::Transfer).to receive(:create_reversal).and_return(Stripe::StripeObject.construct_from(id: 'trr_1'))
      allow(Stripe::Transfer).to receive(:list_reversals) do
        Stripe::ListObject.construct_from(object: 'list', data: reversals_made, has_more: false)
      end
    end

    it "takes the seller's share back from the transfer that paid the earning" do
      expect(Stripe::Transfer).to receive(:create_reversal).
        with('tr_1', hash_including(amount: 1025), hash_including(idempotency_key: "spree-#{reversal.prefixed_id}")).
        and_return(Stripe::StripeObject.construct_from(id: 'trr_1'))

      described_class.new.reverse!(reversal)

      expect(reversal.reload).to be_completed
      expect(reversal.reference).to eq('trr_1')
    end

    # Until the earning is sent there is no transfer to take from, so the
    # reversal stays owed and the pending-transfers job asks again.
    it 'waits while the earning has not reached Stripe' do
      earning.update!(status: 'processing', reference: nil)

      expect(Stripe::Transfer).not_to receive(:create_reversal)

      described_class.new.reverse!(reversal)

      expect(reversal.reload).to be_pending
    end

    it 'takes nothing back from an earning that was never sent' do
      earning.update!(status: 'failed', reference: nil)

      expect(Stripe::Transfer).not_to receive(:create_reversal)

      described_class.new.reverse!(reversal)

      expect(reversal.reload).to be_completed
    end

    # Confirmed by hand, perhaps — the money may well be on the seller's
    # account, so calling the reversal done would be a guess.
    it 'leaves a confirmed earning with no transfer to a person' do
      earning.update!(reference: nil)

      expect { described_class.new.reverse!(reversal) }.to raise_error(Spree::Core::AmbiguousGatewayError)
    end

    # Written while the earning still read the sale's currency, then sent and
    # converted on the way in.
    it 'settles where its earning settled' do
      earning.update!(settled_amount: 39.10, settled_currency: 'EUR')

      described_class.new.reverse!(reversal)

      expect(reversal.reload.settled_currency).to eq('EUR')
      expect(reversal.settled_amount).to eq(-9.43)
    end

    it 'reports a lost answer as an outcome nobody knows' do
      allow(Stripe::Transfer).to receive(:create_reversal).and_raise(Stripe::APIConnectionError, 'timed out')

      expect { described_class.new.reverse!(reversal) }.to raise_error(Spree::Core::AmbiguousGatewayError)
    end

    # An earlier attempt reversed the transfer but never recorded it, and its
    # idempotency key may have expired since — asking again would take the
    # money twice.
    context 'when an earlier attempt already made the reversal' do
      let(:reversals_made) do
        [
          { id: 'trr_other', object: 'transfer_reversal', metadata: { spree_seller_transfer_id: '0' } },
          { id: 'trr_made', object: 'transfer_reversal', metadata: { spree_seller_transfer_id: reversal.id.to_s } }
        ]
      end

      it 'records that reversal instead of making another' do
        expect(Stripe::Transfer).not_to receive(:create_reversal)

        described_class.new.reverse!(reversal)

        expect(reversal.reload).to be_completed
        expect(reversal.reference).to eq('trr_made')
      end
    end

    # Nothing moved, so the retry job may simply ask again.
    it 'leaves a failed lookup to be retried' do
      allow(Stripe::Transfer).to receive(:list_reversals).and_raise(Stripe::APIConnectionError, 'timed out')

      expect { described_class.new.reverse!(reversal) }.to raise_error(Spree::Core::GatewayError) do |error|
        expect(error).not_to be_a(Spree::Core::AmbiguousGatewayError)
      end
      expect(Stripe::Transfer).not_to have_received(:create_reversal)
    end
  end

  describe '#pay!' do
    let(:payout) do
      Spree::SellerPayout.create!(
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        amount: 42.5,
        currency: 'USD'
      )
    end

    before do
      allow(Stripe::Payout).to receive(:create).and_return(Stripe::StripeObject.construct_from(id: 'po_1'))
    end

    it 'sends the settlement to the seller’s bank' do
      expect(Stripe::Payout).to receive(:create).
        with(hash_including(amount: 4250, currency: 'usd'), anything).
        and_return(Stripe::StripeObject.construct_from(id: 'po_1'))

      described_class.new.pay!(payout)
    end

    # The money is the seller's own balance, so the payout is made as them.
    it 'acts as the connected account' do
      expect(Stripe::Payout).to receive(:create).
        with(anything, hash_including(stripe_account: 'acct_seller')).
        and_return(Stripe::StripeObject.construct_from(id: 'po_1'))

      described_class.new.pay!(payout)
    end

    # Stored now, so the confirming webhook matches on Stripe's own id rather
    # than guessing which settlement it meant.
    it 'keeps Stripe’s id for the settlement' do
      described_class.new.pay!(payout)

      expect(payout.reload.reference).to eq('po_1')
    end

    # A settlement is a claim about the outside world whoever makes it.
    it 'leaves it pending until the bank confirms' do
      described_class.new.pay!(payout)

      expect(payout.reload).to be_pending
    end

    it 'carries an idempotency key, so a retry finds the payout it made' do
      expect(Stripe::Payout).to receive(:create).
        with(anything, hash_including(:idempotency_key)).
        and_return(Stripe::StripeObject.construct_from(id: 'po_1'))

      described_class.new.pay!(payout)
    end

    # Keyed to the settlement being attempted, not to the money in it. Stripe
    # caches a refusal against a key for a day, so a key shared with the
    # settlement that was already refused would replay that refusal instead of
    # genuinely trying again — and a refusal releases its earnings precisely so
    # the next sweep can retry them.
    it 'gives a fresh settlement of the same earnings its own key' do
      keys = []
      allow(Stripe::Payout).to receive(:create) do |_attributes, options|
        keys << options[:idempotency_key]
        Stripe::StripeObject.construct_from(id: "po_#{keys.size}")
      end
      transfer = create_seller_transfer(
        status: 'completed',
        seller: seller,
        payout: payout,
        amount: 40,
        order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
      )
      described_class.new.pay!(payout)

      # What a refusal leaves behind: the earnings released, then swept into a
      # settlement of their own.
      payout.fail!
      retried = Spree::SellerPayout.create!(
        provider: 'Spree::PayoutProvider::System',
        seller: seller,
        amount: 40,
        currency: 'USD'
      )
      transfer.update!(payout: retried)
      described_class.new.pay!(retried)

      expect(keys.uniq.size).to eq(2)
    end

    it 'refuses a seller who holds no Stripe account' do
      other = Spree::SellerPayout.create!(
        currency: 'USD',
        amount: 20,
        provider: 'Spree::PayoutProvider::System',
        seller: spree_sellers(:lakeside)
      )

      expect { described_class.new.pay!(other) }.to raise_error(Spree::Core::GatewayError)
    end

    # Stripe may have created the payout before the answer was lost. Core has
    # to hear that the outcome is unknown, because its reaction is the opposite
    # of the one a refusal deserves.
    context 'when the answer is lost on the way back' do
      it 'says so, rather than reporting a refusal' do
        allow(Stripe::Payout).to receive(:create).and_raise(Stripe::APIConnectionError, 'timed out')

        expect { described_class.new.pay!(payout) }.
          to raise_error(Spree::Core::AmbiguousGatewayError)
      end

      # Reusing a key with different parameters means Stripe already holds a
      # payout under it — so something moved, whatever this call thought.
      it 'says the same when Stripe rejects a reused key' do
        allow(Stripe::Payout).to receive(:create).and_raise(Stripe::IdempotencyError, 'key reused')

        expect { described_class.new.pay!(payout) }.
          to raise_error(Spree::Core::AmbiguousGatewayError)
      end

      # Stripe's own 5xx says nothing about whether it processed the request
      # before it broke.
      it 'says the same when Stripe itself errors' do
        allow(Stripe::Payout).to receive(:create).and_raise(Stripe::APIError, 'internal error')

        expect { described_class.new.pay!(payout) }.
          to raise_error(Spree::Core::AmbiguousGatewayError)
      end
    end

    # A refusal is definite, and core is right to release the earnings for it.
    it 'reports an outright refusal as an ordinary failure' do
      allow(Stripe::Payout).to receive(:create).
        and_raise(Stripe::InvalidRequestError.new('insufficient funds', 'amount'))

      expect { described_class.new.pay!(payout) }.to raise_error(Stripe::InvalidRequestError)
    end
  end

  # The column is a cache of what a webhook last said, and a webhook can fail
  # to arrive — an endpoint never registered, a delivery dropped. A seller who
  # has finished onboarding must not be left looking at a checklist that says
  # they have not while Stripe is ready to pay them.
  # A transfer is credited on fulfilment but funded by the customer's charge,
  # so the money reaches the seller only when that charge settles. Stripe
  # refuses a payout for more than the balance holds, so the sweep has to ask.
  describe '#available_payout' do
    def balance(entries)
      Stripe::StripeObject.construct_from(
        available: entries.map { |currency, amount| { currency: currency, amount: amount } }
      )
    end

    it 'reports what the account can send, in major units' do
      allow(Stripe::Balance).to receive(:retrieve).and_return(balance('usd' => 30_269))

      expect(described_class.new.available_payout(seller, 'USD')).to eq(302.69)
    end

    it 'asks as the connected account, since it is their balance' do
      expect(Stripe::Balance).to receive(:retrieve).
        with(anything, hash_including(stripe_account: 'acct_seller')).
        and_return(balance('usd' => 1_000))

      described_class.new.available_payout(seller, 'USD')
    end

    it 'sums the parts a balance is split into' do
      allow(Stripe::Balance).to receive(:retrieve).and_return(balance([['usd', 600], ['usd', 400]]))

      expect(described_class.new.available_payout(seller, 'USD')).to eq(10)
    end

    # The cross-border case: a GB account settles in GBP, so a ledger
    # denominated in USD has nothing that account can send.
    it 'reports nothing for a currency the account does not hold' do
      allow(Stripe::Balance).to receive(:retrieve).and_return(balance('gbp' => 12_254))

      expect(described_class.new.available_payout(seller, 'USD')).to eq(0)
    end

    it 'refuses to guess when Stripe cannot be reached' do
      allow(Stripe::Balance).to receive(:retrieve).and_raise(Stripe::APIConnectionError, 'timed out')

      expect { described_class.new.available_payout(seller, 'USD') }.
        to raise_error(Spree::Core::AmbiguousGatewayError)
    end

    it 'refuses a seller with no account rather than reporting zero' do
      seller.external_references.destroy_all

      expect { described_class.new.available_payout(seller.reload, 'USD') }.
        to raise_error(Spree::Core::GatewayError)
    end
  end

  describe '#onboarded?' do
    def stub_account(payouts_enabled:)
      allow(Stripe::Account).to receive(:retrieve).and_return(
        Stripe::StripeObject.construct_from(
          id: 'acct_seller', payouts_enabled: payouts_enabled, requirements: { disabled_reason: nil, errors: [] }
        )
      )
    end

    it 'believes Stripe over a column no webhook has written' do
      seller.update!(payouts_enabled_at: nil)
      stub_account(payouts_enabled: true)

      expect(described_class.new.onboarded?(seller)).to be(true)
    end

    it 'believes Stripe when it withdraws the capability' do
      seller.update!(payouts_enabled_at: Time.current)
      stub_account(payouts_enabled: false)

      expect(described_class.new.onboarded?(seller)).to be(false)
    end

    # Stripe being unreachable must not read as "this seller cannot be paid".
    it 'falls back to what we were last told when Stripe cannot be reached' do
      seller.update!(payouts_enabled_at: Time.current)
      allow(Stripe::Account).to receive(:retrieve).and_raise(Stripe::APIError.new('boom'))

      expect(described_class.new.onboarded?(seller)).to be(true)
    end

    # Nothing can be paid into an account the platform cannot reach, so the
    # stamp a webhook once wrote must not keep transfers being attempted.
    context 'when the platform can no longer reach the account' do
      before do
        seller.update!(payouts_enabled_at: Time.current)
        allow(Stripe::Account).to receive(:retrieve).and_raise(unreachable_account_error)
      end

      it 'reads as not onboarded and forgets that the seller was payable' do
        expect(described_class.new.onboarded?(seller)).to be(false)
        expect(seller.reload.payouts_enabled_at).to be_nil
      end

      # A state of the seller, shown on their checklist, not a fault.
      it 'does not report it' do
        expect(Rails.error).not_to receive(:report)

        described_class.new.onboarded?(seller)
      end
    end

    # The seller was moved to a new account between the read and the write:
    # what Stripe said of the old one must not reach the new one.
    it 'does not write an answer about an account that is no longer the seller\'s' do
      seller.update!(payouts_enabled_at: nil)
      allow(Stripe::Account).to receive(:retrieve) do
        Spree::Seller.find(seller.id).set_payout_account_reference(described_class, 'acct_replacement')
        Stripe::StripeObject.construct_from(
          id: 'acct_seller', payouts_enabled: true, requirements: { disabled_reason: nil, errors: [] }
        )
      end

      described_class.new.onboarded?(seller)

      expect(seller.reload.payouts_enabled_at).to be_nil
    end

    # Account A was replaced by B, which Stripe has enabled, while A's
    # refusal was on its way back: it must not pause B.
    it 'does not let an old account\'s refusal clear the stamp of its replacement' do
      replacement_stamp = 1.hour.ago.change(usec: 0)
      allow(Stripe::Account).to receive(:retrieve) do
        record = Spree::Seller.find(seller.id)
        record.set_payout_account_reference(described_class, 'acct_replacement')
        record.update!(payouts_enabled_at: replacement_stamp)
        raise unreachable_account_error
      end

      expect(described_class.new.onboarded?(seller)).to be(false)
      expect(seller.reload.payouts_enabled_at).to eq(replacement_stamp)
    end

    # One checklist asks the same account three questions.
    it 'asks Stripe and reports a failure once per instance' do
      allow(Stripe::Account).to receive(:retrieve).and_raise(Stripe::APIError.new('boom'))
      expect(Rails.error).to receive(:report).once

      provider = described_class.new
      provider.onboarded?(seller)
      provider.onboarding_state(seller)
      provider.onboarding_message(seller)

      expect(Stripe::Account).to have_received(:retrieve).once
    end
  end

  describe '#onboarding_state' do
    def account(payouts_enabled:, disabled_reason: nil, errors: [])
      Stripe::StripeObject.construct_from(
        id: 'acct_seller',
        payouts_enabled: payouts_enabled,
        requirements: { disabled_reason: disabled_reason, errors: errors }
      )
    end

    def stub_account(**attrs)
      allow(Stripe::Account).to receive(:retrieve).and_return(account(**attrs))
    end

    it 'has nothing to say about a seller who can be paid' do
      stub_account(payouts_enabled: true)

      expect(described_class.new.onboarding_state(seller)).to be_nil
    end

    it 'asks the seller to finish when Stripe is waiting on them' do
      stub_account(payouts_enabled: false, disabled_reason: 'requirements.past_due')

      expect(described_class.new.onboarding_state(seller)).to eq(:action)
    end

    # Nobody can hurry a review, so this must not read as "go and finish".
    it 'reports a review in progress as pending' do
      stub_account(payouts_enabled: false, disabled_reason: 'requirements.pending_verification')

      expect(described_class.new.onboarding_state(seller)).to eq(:pending)
    end

    it 'reports an account under review as pending' do
      stub_account(payouts_enabled: false, disabled_reason: 'under_review')

      expect(described_class.new.onboarding_state(seller)).to eq(:pending)
    end

    it 'reports a refusal as rejected' do
      stub_account(payouts_enabled: false, disabled_reason: 'rejected.fraud')

      expect(described_class.new.onboarding_state(seller)).to eq(:rejected)
    end

    # A checklist asking why it is stuck must not take the page down because
    # Stripe is unreachable.
    it 'stays quiet when Stripe cannot be reached' do
      allow(Stripe::Account).to receive(:retrieve).and_raise(Stripe::APIError.new('boom'))

      expect(described_class.new.onboarding_state(seller)).to be_nil
    end

    # Onboarding again opens them an account this platform owns.
    it 'asks the seller to set up payouts again when the account cannot be reached' do
      allow(Stripe::Account).to receive(:retrieve).and_raise(unreachable_account_error)

      provider = described_class.new
      expect(provider.onboarding_state(seller)).to eq(:action)
      expect(provider.onboarding_message(seller)).to eq(I18n.t('spree.stripe.errors.connected_account_unreachable'))
    end

    # A restricted key missing a permission is the operator's to fix, not the
    # seller's — it must not send them round onboarding.
    it 'stays quiet when the key lacks a permission rather than the account' do
      allow(Stripe::Account).to receive(:retrieve).
        and_raise(Stripe::PermissionError.new('The provided key does not have the required permissions', http_status: 403))

      expect(described_class.new.onboarding_state(seller)).to be_nil
    end

    it 'has nothing to say about a seller who holds no account' do
      other = spree_sellers(:lakeside)

      expect(described_class.new.onboarding_state(other)).to be_nil
    end
  end

  describe '#onboarding_message' do
    it 'passes on what Stripe said, so the seller knows what to fix' do
      allow(Stripe::Account).to receive(:retrieve).and_return(
        Stripe::StripeObject.construct_from(
          id: 'acct_seller',
          payouts_enabled: false,
          requirements: {
            disabled_reason: 'requirements.past_due',
            errors: [{ code: 'verification_document_not_readable', reason: 'The image supplied isn’t readable.' }]
          }
        )
      )

      expect(described_class.new.onboarding_message(seller)).to eq('The image supplied isn’t readable.')
    end

    # A field simply not provided yet has no error and nothing to say.
    it 'says nothing when Stripe reported no failure' do
      allow(Stripe::Account).to receive(:retrieve).and_return(
        Stripe::StripeObject.construct_from(
          id: 'acct_seller', payouts_enabled: false,
          requirements: { disabled_reason: 'requirements.past_due', errors: [] }
        )
      )

      expect(described_class.new.onboarding_message(seller)).to be_nil
    end
  end

  describe '.sends_payouts?' do
    it 'is true, because a settlement creates a payout to the seller\'s bank' do
      expect(described_class.sends_payouts?).to be(true)
    end
  end

  describe '.available_for_store?' do
    it 'is false without an active Stripe payment method' do
      gateway.update!(active: false)

      expect(described_class.available_for_store?(store)).to be(false)
    end

    it 'is true when the store charges through Stripe' do
      expect(described_class.available_for_store?(store)).to be(true)
    end

    it 'is false while two Stripe accounts are active' do
      SpreeStripe::Gateway.create!(
        preferences: { publishable_key: ENV.fetch('STRIPE_PUBLISHABLE_KEY', 'pk_test_1234567890'),
                       secret_key: ENV.fetch('STRIPE_SECRET_KEY', 'sk_test_1234567890') },
        store: store,
        name: 'Stripe EU'
      )

      expect(described_class.available_for_store?(store)).to be(false)
    end
  end
end
