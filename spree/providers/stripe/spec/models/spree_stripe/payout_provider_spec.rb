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

  describe '#transfer!' do
    it 'sends the seller their earning and records what Stripe called it' do
      described_class.new.transfer!(seller_transfer)

      expect(seller_transfer.reload).to be_completed
      expect(seller_transfer.reference).to eq('tr_1')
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

      before do
        payment
        allow(Stripe::Charge).to receive(:retrieve).and_return(charge)
      end

      let(:charge) do
        Stripe::StripeObject.construct_from(
          id: 'ch_1', amount: 10_000, currency: 'usd',
          balance_transaction: { amount: 10_000, currency: 'usd' }
        )
      end

      # The charge is taken in the order's currency but lands on the platform in
      # its settlement currency, and Stripe only funds a transfer in that one:
      # "The currency of source_transaction's balance transaction (usd) must be
      # the same as the transfer currency (gbp)".
      context 'when the charge settled in another currency than the sale' do
        let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
        let(:seller_transfer) { create_seller_transfer(seller: seller, order: order, amount: 42.5, currency: 'GBP') }
        let(:charge) do
          Stripe::StripeObject.construct_from(
            id: 'ch_1', amount: 10_000, currency: 'gbp',
            balance_transaction: { amount: 12_700, currency: 'usd' }
          )
        end

        it 'sends its share of what the charge settled for, in that currency' do
          expect(Stripe::Transfer).to receive(:create) do |payload, _options|
            expect(payload).to include(source_transaction: 'ch_1', currency: 'usd', amount: 5397)
            Stripe::StripeObject.construct_from(id: 'tr_1')
          end

          described_class.new.transfer!(seller_transfer)

          expect(seller_transfer.reload).to be_completed
          expect(seller_transfer.currency).to eq('GBP')
        end
      end

      # One minor unit of the sale that is worth less than one of the
      # settlement currency (a yen sale settled in dollars, say) rounds to
      # nothing, which Stripe refuses. The figures here only need that ratio.
      context 'when its share of the settled charge rounds to nothing' do
        let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
        let(:seller_transfer) { create_seller_transfer(seller: seller, order: order, amount: BigDecimal('0.01'), currency: 'GBP') }
        let(:charge) do
          Stripe::StripeObject.construct_from(
            id: 'ch_1', amount: 10_000, currency: 'gbp',
            balance_transaction: { amount: 5_000, currency: 'usd' }
          )
        end

        it 'settles the earning for nothing without asking Stripe' do
          described_class.new.transfer!(seller_transfer)

          expect(Stripe::Transfer).not_to have_received(:create)
          expect(seller_transfer.reload).to be_completed
          expect(seller_transfer.settled_amount).to eq(0)
          expect(seller_transfer.settled_currency).to eq('USD')
        end
      end

      # Stripe settles what was captured, so a partly captured charge is shared
      # out by its captured amount, not the amount first authorised.
      context 'when the charge was only partly captured' do
        let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
        let(:seller_transfer) { create_seller_transfer(seller: seller, order: order, amount: 20, currency: 'GBP') }
        let(:charge) do
          Stripe::StripeObject.construct_from(
            id: 'ch_1', amount: 10_000, amount_captured: 5_000, currency: 'gbp',
            balance_transaction: { amount: 6_350, currency: 'usd' }
          )
        end

        it 'takes its share of what was captured' do
          described_class.new.transfer!(seller_transfer)

          expect(Stripe::Transfer).to have_received(:create).
            with(hash_including(currency: 'usd', amount: 2540), anything)
        end
      end

      # An earning larger than what was captured cannot be funded from the
      # charge; sending part of it would complete the row and short the seller.
      context 'when the earning exceeds what was captured' do
        let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
        let(:seller_transfer) { create_seller_transfer(seller: seller, order: order, amount: 20, currency: 'GBP') }
        let(:charge) do
          Stripe::StripeObject.construct_from(
            id: 'ch_1', amount: 10_000, amount_captured: 1_000, currency: 'gbp',
            balance_transaction: { amount: 1_270, currency: 'usd' }
          )
        end

        it 'refuses rather than paying part of the earning' do
          expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Spree::Core::GatewayError) do |error|
            expect(error).not_to be_a(Spree::Core::AmbiguousGatewayError)
            expect(error.message).to include('exceeds what charge ch_1 captured')
          end
          expect(Stripe::Transfer).not_to have_received(:create)
          expect(seller_transfer.reload).not_to be_completed
        end
      end

      # One minor unit over what was captured, at a rate that would round the
      # excess away once converted.
      context 'when the earning exceeds what was captured by the smallest unit' do
        let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
        let(:seller_transfer) do
          create_seller_transfer(seller: seller, order: order, amount: BigDecimal('100.01'), currency: 'GBP')
        end
        let(:charge) do
          Stripe::StripeObject.construct_from(
            id: 'ch_1', amount: 10_000, amount_captured: 10_000, currency: 'gbp',
            balance_transaction: { amount: 9_000, currency: 'usd' }
          )
        end

        it 'still refuses' do
          expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Spree::Core::GatewayError)
          expect(Stripe::Transfer).not_to have_received(:create)
          expect(seller_transfer.reload).not_to be_completed
        end
      end

      # Stripe moves three-decimal currencies only in steps of 0.010.
      context 'when the charge settled in a three-decimal currency' do
        let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
        let(:seller_transfer) { create_seller_transfer(seller: seller, order: order, amount: 42.5, currency: 'GBP') }
        let(:charge) do
          Stripe::StripeObject.construct_from(
            id: 'ch_1', amount: 10_000, currency: 'gbp',
            balance_transaction: { amount: 38_777, currency: 'kwd' }
          )
        end

        it 'rounds its share down to an amount Stripe takes' do
          described_class.new.transfer!(seller_transfer)

          expect(Stripe::Transfer).to have_received(:create).
            with(hash_including(currency: 'kwd', amount: 16_480), anything)
        end
      end

      # Nothing has been sent when the look-up fails, so the earning must stay
      # with the retry job rather than be parked as an outcome nobody knows.
      it 'leaves a failed charge look-up to be retried' do
        allow(Stripe::Charge).to receive(:retrieve).and_raise(Stripe::APIConnectionError, 'timed out')

        expect { described_class.new.transfer!(seller_transfer) }.to raise_error(Spree::Core::GatewayError) do |error|
          expect(error).not_to be_a(Spree::Core::AmbiguousGatewayError)
        end
        expect(Stripe::Transfer).not_to have_received(:create)
      end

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
    let(:transfer) do
      Stripe::StripeObject.construct_from(id: 'tr_1', amount: 4250, amount_reversed: 0, currency: 'usd')
    end

    before do
      allow(Stripe::Transfer).to receive(:create_reversal).and_return(Stripe::StripeObject.construct_from(id: 'trr_1'))
      allow(Stripe::Transfer).to receive(:retrieve).with('tr_1', anything).and_return(transfer)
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

    # The earning was drawn from a charge that settled in another currency, so
    # its transfer moved that currency, and Stripe reads a reversal's amount
    # in the transfer's own currency.
    context 'when the earning was sent in the charge\'s settlement currency' do
      let(:order) { spree_orders(:empty).tap { |o| o.update!(seller: seller, total: 100, currency: 'GBP') } }
      let(:earning) do
        create_seller_transfer(status: 'completed', seller: seller, order: order, amount: 42.5, currency: 'GBP',
                               reference: 'tr_1')
      end
      let(:reversal) do
        create_seller_transfer(kind: 'refund_reversal', seller: seller, order: order, reversed_from: earning,
                               amount: -10.25, currency: 'GBP')
      end
      let(:transfer) do
        Stripe::StripeObject.construct_from(id: 'tr_1', amount: 5397, amount_reversed: 0, currency: 'usd')
      end

      it 'takes back the same share of what the transfer moved' do
        described_class.new.reverse!(reversal)

        expect(Stripe::Transfer).to have_received(:create_reversal).with('tr_1', hash_including(amount: 1301), anything)
        expect(reversal.reload).to be_completed
      end

      context 'when earlier reversals have taken most of it back' do
        let(:transfer) do
          Stripe::StripeObject.construct_from(id: 'tr_1', amount: 5397, amount_reversed: 4800, currency: 'usd')
        end

        it 'never asks for more than the transfer has left to give back' do
          described_class.new.reverse!(reversal)

          expect(Stripe::Transfer).to have_received(:create_reversal).
            with('tr_1', hash_including(amount: 597), anything)
        end

        # 597 of the 1301 the full share would have been, so 4.70 of the 10.25.
        it 'records only what was actually taken back' do
          described_class.new.reverse!(reversal)

          expect(reversal.reload.settled_amount).to eq(BigDecimal('-4.70'))
          expect(reversal.settled_currency).to eq('GBP')
        end
      end

      context 'when the transfer has nothing left to give back' do
        let(:transfer) do
          Stripe::StripeObject.construct_from(id: 'tr_1', amount: 5397, amount_reversed: 5397, currency: 'usd')
        end

        it 'closes the reversal without asking Stripe for nothing' do
          described_class.new.reverse!(reversal)

          expect(Stripe::Transfer).not_to have_received(:create_reversal)
          expect(reversal.reload).to be_completed
          expect(reversal.settled_amount).to eq(0)
        end
      end

      # An earlier attempt made a capped reversal but never recorded it.
      context 'when an earlier attempt already made a capped reversal' do
        let(:reversals_made) do
          [{ id: 'trr_made', object: 'transfer_reversal', amount: 597, currency: 'usd',
             metadata: { spree_seller_transfer_id: reversal.id.to_s } }]
        end

        it 'records what that reversal actually took back' do
          described_class.new.reverse!(reversal)

          expect(Stripe::Transfer).not_to have_received(:create_reversal)
          expect(reversal.reload.reference).to eq('trr_made')
          expect(reversal.settled_amount).to eq(BigDecimal('-4.70'))
        end
      end

      # Rounding the request down to whole cents must not leave the ledger
      # recording the unrounded part, nor a different figure on retry.
      context 'when the request rounds down' do
        let(:earning) do
          create_seller_transfer(status: 'completed', seller: seller, order: order, amount: 1, currency: 'GBP',
                                 reference: 'tr_1')
        end
        let(:reversal) do
          create_seller_transfer(kind: 'refund_reversal', seller: seller, order: order, reversed_from: earning,
                                 amount: BigDecimal('-0.51'), currency: 'GBP')
        end
        let(:transfer) do
          Stripe::StripeObject.construct_from(id: 'tr_1', amount: 127, amount_reversed: 0, currency: 'usd')
        end

        it 'records the share of the transfer actually sent' do
          described_class.new.reverse!(reversal)

          expect(Stripe::Transfer).to have_received(:create_reversal).with('tr_1', hash_including(amount: 64), anything)
          expect(reversal.reload.settled_amount).to eq(BigDecimal('-0.50'))
        end

        context 'when a retry finds the reversal already made' do
          let(:reversals_made) do
            [{ id: 'trr_made', object: 'transfer_reversal', amount: 64, currency: 'usd',
               metadata: { spree_seller_transfer_id: reversal.id.to_s } }]
          end

          it 'records the same figure' do
            described_class.new.reverse!(reversal)

            expect(reversal.reload.settled_amount).to eq(BigDecimal('-0.50'))
          end
        end
      end

      it 'takes nothing back from an earning that settled for nothing' do
        earning.update!(reference: nil, settled_amount: 0, settled_currency: 'USD')

        described_class.new.reverse!(reversal)

        expect(Stripe::Transfer).not_to have_received(:create_reversal)
        expect(reversal.reload).to be_completed
        expect(reversal.settled_amount).to eq(0)
      end

      it 'leaves a failed transfer look-up to be retried' do
        allow(Stripe::Transfer).to receive(:retrieve).and_raise(Stripe::APIConnectionError, 'timed out')

        expect { described_class.new.reverse!(reversal) }.to raise_error(Spree::Core::GatewayError) do |error|
          expect(error).not_to be_a(Spree::Core::AmbiguousGatewayError)
        end
        expect(Stripe::Transfer).not_to have_received(:create_reversal)
      end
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
