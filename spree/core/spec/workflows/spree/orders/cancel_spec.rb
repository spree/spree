require 'spec_helper'

module Spree
  describe Orders::Cancel do
    use_record_fixtures

    subject { described_class }

    let(:order) { spree_orders(:placed) }
    let!(:user) { spree_admin_users(:admin) }

    let(:result) { subject.call(order: order, canceler: user) }

    # Cancelling the order cancels its fulfillments through the fulfillment
    # workflow rather than reimplementing the restock, so extension hooks and
    # guards registered there apply to an order cancellation too.
    describe 'fulfillments' do
      let(:order) { spree_orders(:ready_to_ship) }

      before { Spree.hooks.clear! }
      after { Spree.hooks.clear! }

      it 'cancels each fulfillment through Fulfillments::Cancel' do
        seen = []
        Spree.hooks.register('fulfillments.cancel.after_cancel') { |flow| seen << flow.fulfillment }

        subject.call(order: order, canceler: user)

        expect(seen).to eq(order.fulfillments.to_a)
        expect(order.fulfillments.reload).to all(be_canceled)
      end

      # The goods never left the shelf — placement only promised them — so
      # cancelling withdraws the promise and leaves the physical count alone.
      it 'withdraws the promise made at placement' do
        fulfillment = order.fulfillments.first
        variant = fulfillment.fulfillment_items.first.variant
        quantity = fulfillment.fulfillment_items.where(variant_id: variant.id).sum(:quantity)
        stock_level = fulfillment.stock_location.stock_level(variant)
        fulfillment.stock_location.allocate(variant, quantity, fulfillment)

        count_on_hand_before = stock_level.reload.count_on_hand

        expect { subject.call(order: order, canceler: user) }.
          to change { stock_level.reload.allocated_count }.by(-quantity)

        expect(stock_level.reload.count_on_hand).to eq(count_on_hand_before)
      end

      it 'withdraws what an edit after placement added to the promise' do
        fulfillment = order.fulfillments.first
        line_item = order.line_items.first
        variant = line_item.variant
        placed_quantity = line_item.quantity
        stock_level = fulfillment.stock_location.stock_level(variant)
        fulfillment.stock_location.allocate(variant, placed_quantity, fulfillment)

        Spree::Orders::Update.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: placed_quantity + 1 }] })

        expect { subject.call(order: order.reload, canceler: user) }.
          to change { stock_level.reload.allocated_count }.by(-(placed_quantity + 1))
      end

      # A canceled parcel's items keep their backordered status, but the stock
      # they waited on is no longer owed, so the order stops reading backorder.
      it 'moves a backordered order to canceled' do
        order.fulfillment_items.update_all(status: 'backordered')
        order.update_statuses!

        expect { subject.call(order: order, canceler: user) }.
          to change { order.reload.fulfillment_status }.from('backorder').to('canceled')
      end

      # The carrier calls are batched after the order transaction commits, so
      # they must still happen — just not from inside the fulfillment workflow.
      it 'tells each provider to stand down' do
        expect_any_instance_of(Spree::FulfillmentProvider::Manual).
          to receive(:cancel_fulfillment).at_least(:once)

        subject.call(order: order, canceler: user)
      end
    end

    shared_examples 'tries to cancel' do
      context 'completed order' do
        it { expect(result).to be_success }
        it { expect { result }.to change(order, :status).to('canceled') }
        it { expect(result.value).to eq(order) }

        it 'publishes order.canceled event', :events do
          allow(Spree::Events).to receive(:publish)
          result
          expect(Spree::Events).to have_received(:publish).with('order.canceled', kind_of(Hash), hash_including(:notify_customer))
        end
      end

      context 'an order whose goods have gone out' do
        let(:order) { spree_orders(:placed) }

        before { order.update_columns(fulfillment_status: 'fulfilled') }

        it { expect(result).to be_failure }

        it 'says why it refused' do
          expect(result.error.value.full_messages.join).
            to include(I18n.t('spree.errors.messages.not_cancellable'))
        end
      end

      context 'incomplete order' do
        let(:order) { spree_orders(:unpacked) }

        it { expect(result).to be_failure }
        it { expect(result.error).to be_present }

        it 'does not publish order.canceled event', :events do
          allow(Spree::Events).to receive(:publish)
          result
          expect(Spree::Events).not_to have_received(:publish).with('order.canceled', any_args)
        end
      end
    end

    context 'with canceler passed' do
      it_behaves_like 'tries to cancel'

      it { expect { result }.to change(order, :canceler).to(user) }
    end

    context 'without canceler passed' do
      let(:user) { nil }

      it_behaves_like 'tries to cancel'
    end

    describe 'gift cards the order bought' do
      let(:line_item) { Spree::LineItem.create!(order: order, variant: gift_card_product.default_variant, quantity: 2, price: 50) }
      let(:gift_card_product) { spree_products(:shirt).tap { |product| product.update!(gift_card: true) } }
      let!(:unused) { Spree::GiftCard.create!(amount: 10, line_item: line_item, store: order.store) }
      let!(:spent) do
        Spree::GiftCard.create!(
          line_item: line_item,
          store: order.store,
          amount: 50,
          amount_used: 10,
          status: 'partially_redeemed'
        )
      end

      it 'cancels the unused ones and leaves a spent one alone when the money goes back' do
        allow_any_instance_of(described_class).to receive(:settle_payments)
        expect(subject.call(order: order, canceler: user, refund_payments: true)).to be_success

        expect(unused.reload).to be_canceled
        expect(spent.reload.status).to eq('partially_redeemed')
      end

      it 'leaves the buyer their cards when the store keeps the money' do
        expect(result).to be_success
        expect(unused.reload).not_to be_canceled
      end
    end

    describe 'tax lifecycle' do
      it 'reverses the filed tax document so the sale leaves the liability' do
        provider = instance_double(Spree::TaxProvider::Internal, void: nil, estimate: nil)
        allow(order).to receive(:tax_provider).and_return(provider)

        result

        expect(provider).to have_received(:void).with(order)
      end

      # The cancellation and its payments are settled before the void runs, and
      # the steps after it update statuses and announce it — so raising left a
      # cancelled order half-recorded and reported a failure.
      it 'cancels the order even when the tax engine cannot be reached' do
        provider = instance_double(Spree::TaxProvider::Internal, estimate: nil)
        allow(provider).to receive(:void).
          and_raise(Spree::Tax::ProviderUnavailable.new('Failed to open TCP connection'))
        allow(order).to receive(:tax_provider).and_return(provider)
        allow(Rails.error).to receive(:report)

        expect(result).to be_success
        expect(order.reload).to be_canceled
        # Void is idempotent, so a standing document can follow — but the gap
        # is reported rather than dropped.
        expect(Rails.error).to have_received(:report).
          with(instance_of(Spree::Tax::ProviderUnavailable), hash_including(source: 'spree.orders.cancel'))
      end
    end

    # A split checkout is the one flow where the refund amount is read: the
    # payment is shared, so what comes back is this order's own share.
    describe 'refunding a share of a shared payment' do
      let(:order) { spree_orders(:placed).tap { |order| order.update!(order_group: Spree::OrderGroup.create!(customer: spree_customers(:jane), currency: 'USD', email: 'buyer@example.com')) } }
      let!(:split) do
        Spree::PaymentSplit.create!(
          payment: create_payment(order: spree_orders(:other_placed), response_code: 'BGS-1'),
          refunded_amount: 0,
          order: order,
          currency: order.currency,
          authorized_amount: BigDecimal(30),
          captured_amount: BigDecimal(30)
        )
      end

      # The amount arrives from JSON as a string, and money comparison further
      # down raises on one — so the workflow has to coerce before comparing.
      it 'accepts the amount as a string, as the API delivers it' do
        expect(Spree.refund_create_workflow).to receive(:call).
          with(hash_including(amount: BigDecimal('25'))).
          and_return(Spree::ServiceModule::Result.new(true, nil, nil))

        result = subject.call(order: order, canceler: user, refund_payments: true, refund_amount: '25.00')

        expect(result).to be_success
      end

      # A sibling's unanswered refund comes out of the sibling's share, so it
      # must not stop this order from being canceled and refunded.
      it "is not held up by another order's refund whose outcome is unknown" do
        sibling_refund = create_refund(payment: split.payment, amount: 1, status: 'requested', transaction_id: nil)
        sibling_refund.update_columns(order_id: spree_orders(:other_placed).id)
        allow(Spree.refund_create_workflow).to receive(:call).and_return(Spree::ServiceModule::Result.new(true, nil, nil))

        result = subject.call(order: order, canceler: user, refund_payments: true, refund_amount: '25.00')

        expect(result).to be_success
      end
    end

    # Every completed payment is settled through the gateway's own cancel verb,
    # whatever `refund_payments` says: a plain gateway voids it, and Stripe —
    # which cannot void a drawn charge — refunds. The flag governs the shared
    # payment of a split checkout, which is settled by hand below.
    describe 'settling a completed payment' do
      let(:order) { spree_orders(:other_placed) }
      let!(:payment) { create_payment(response_code: 'BGS-2', order: order, amount: order.total, status: 'completed') }

      it 'hands it to the gateway to settle' do
        expect_any_instance_of(Spree::Payment).to receive(:cancel!)

        subject.call(order: order, canceler: user)
      end

      it 'voids it on a gateway that can, leaving nothing half-settled' do
        subject.call(order: order, canceler: user)

        expect(payment.reload).to be_void
      end

      # Stripe and PayPal cannot void a drawn charge: they refund it or, when
      # the operator keeps the money, leave it standing. The order must then
      # still read as paid.
      context 'on a gateway that cannot void a captured charge' do
        before do
          allow_any_instance_of(Spree::Gateway::Bogus).to receive(:can_void?) { |_gateway, payment| !payment.completed? }
          allow_any_instance_of(Spree::Gateway::Bogus).to receive(:cancel).and_wrap_original do |original, response_code, payment, refund:|
            next original.call(response_code, payment, refund: refund) unless refund

            Spree.refund_create_workflow.call(payment: payment, reason: Spree::RefundReason.order_canceled_reason(payment.owner.store))
            Spree::PaymentResponse.new(true, 'refunded', {}, authorization: payment.response_code)
          end
        end

        it 'keeps the payment completed and the order paid when the money is kept' do
          subject.call(order: order, canceler: user)

          expect(payment.reload).to be_completed
          expect(order.reload.payment_total).to eq(payment.amount)
        end

        it 'keeps the payment completed with the refund recorded when the money is given back' do
          subject.call(order: order, canceler: user, refund_payments: true)

          expect(payment.reload).to be_completed
          expect(payment.refunds.sum(:amount)).to eq(payment.amount)
          expect(order.reload.payment_total).to eq(0)
        end
      end
    end

    # A gift card pays through store credit drawn from it. Cancelling the order
    # gives that money back to the card itself, so it can be spent again.
    describe 'an order paid by a gift card' do
      let(:store) { @default_store }
      let(:customer) { spree_customers(:jane) }
      let(:cart) { spree_carts(:ready_for_delivery).tap { |cart| cart.update!(customer: customer) } }
      let(:gift_card) { Spree::GiftCard.create!(store: store, amount: cart.total + 56) }
      let(:order) { place_order_with_gift_card(cart) }

      before do
        unless Spree::PaymentMethod::StoreCredit.exists?
          Spree::PaymentMethod::StoreCredit.create!(
            name: 'Store Credit 1',
            auto_capture: true,
            store: store
          )
        end
        cart.recalculate_totals!
      end

      def place_order_with_gift_card(cart)
        expect(cart.apply_gift_card(gift_card)).to be_success
        Spree::Carts::Complete.call(cart: cart.reload).value
      end

      def store_credit_for(order)
        order.payments.store_credits.first.source.reload
      end

      shared_examples 'returns the money to the card' do
        it 'restores the whole balance on the card' do
          spent = order.total
          expect(gift_card.reload.amount_used).to eq(spent)

          expect(subject.call(order: order, canceler: user)).to be_success

          gift_card.reload
          expect(gift_card.amount_used).to eq(0)
          expect(gift_card.amount_remaining).to eq(gift_card.amount)
          expect(gift_card.status).to eq('active')
          expect(gift_card.redeemed_at).to be_nil
          expect(gift_card.spendable_amount).to eq(gift_card.amount)
        end

        # The store credit only carried the card's money; what it gives back
        # is the card's, never a second balance the customer can spend.
        it 'releases the store credit made from the card without crediting the customer' do
          subject.call(order: order, canceler: user)

          expect(store_credit_for(order).amount_used).to eq(0)
          expect(order.payments.store_credits.reload).to all(be_void)
          expect(customer.total_available_store_credit(order.currency, store)).to eq(0) if customer
        end

        it 'gives the money back once when the order is cancelled again' do
          subject.call(order: order, canceler: user)
          subject.call(order: order.reload, canceler: user)

          expect(gift_card.reload.amount_used).to eq(0)
        end
      end

      context 'for a signed-in customer' do
        it_behaves_like 'returns the money to the card'
      end

      context 'for a guest' do
        let(:customer) { nil }

        it_behaves_like 'returns the money to the card'
      end

      context 'when the card was only authorized at checkout' do
        before { Spree::PaymentMethod::StoreCredit.first.update!(capture_method: 'manual') }

        it 'releases the authorization back to the card' do
          expect(order.payments.store_credits.first).to be_pending

          subject.call(order: order, canceler: user)

          expect(gift_card.reload.amount_used).to eq(0)
          expect(store_credit_for(order).amount_authorized).to eq(0)
          expect(order.payments.store_credits.reload).to all(be_void)
        end
      end

      context 'when another order still holds part of the card' do
        let(:other_cart) do
          spree_carts(:ready_to_complete).tap do |cart|
            cart.payments.destroy_all
            cart.update!(customer: customer)
          end
        end
        let(:gift_card) { Spree::GiftCard.create!(store: store, amount: cart.total + other_cart.total + 10) }

        it 'gives back only this order and keeps the card partly redeemed' do
          other_cart.recalculate_totals!
          other_order = place_order_with_gift_card(other_cart)

          subject.call(order: order, canceler: user)

          gift_card.reload
          expect(gift_card.amount_used).to eq(other_order.total)
          expect(gift_card.status).to eq('partially_redeemed')
        end
      end

      # Older data can hold a completed payment with no store credit record
      # behind its code. The cancellation still finishes rather than stopping
      # after the order was marked canceled.
      it 'finishes the cancellation when the payment has no store credit record' do
        payment = order.payments.store_credits.first
        payment.update_column(:response_code, 'LEGACY-CODE')
        allow(Rails.error).to receive(:report)

        expect(subject.call(order: order, canceler: user)).to be_success
        expect(payment.reload).to be_void
        expect(Rails.error).to have_received(:report).with(an_instance_of(Spree::Core::GatewayError), hash_including(handled: true))
      end

      it 'gives the money back once when the payment is refunded before the order is cancelled' do
        payment = order.payments.store_credits.first
        Spree.refund_create_workflow.call(payment: payment, amount: payment.amount, reason: Spree::RefundReason.create!(
          name: 'Refund for return 1'
        ))

        expect(gift_card.reload.amount_used).to eq(0)

        subject.call(order: order.reload, canceler: user)

        expect(gift_card.reload.amount_used).to eq(0)
      end
    end

    describe 'a payment waiting on its provider' do
      let(:order) { spree_orders(:other_placed) }
      let!(:payment) { create_payment(response_code: 'BGS-3', order: order, amount: order.total, status: 'requested') }

      it 'refuses to cancel the order' do
        result = subject.call(order: order, canceler: user)

        expect(result).to be_failure
        expect(order.errors[:base]).to include(I18n.t('spree.payment_requested_awaiting_provider'))
        expect(order.reload).not_to be_canceled
        expect(payment.reload).to be_requested
      end
    end

    describe 'a refund whose outcome at the provider is unknown' do
      let(:order) { spree_orders(:other_placed) }
      let!(:payment) { create_payment(response_code: 'BGS-6', order: order, amount: order.total, status: 'completed') }

      before { create_refund(payment: payment, amount: order.total, status: 'requested', transaction_id: nil) }

      it 'refuses a refunding cancellation, which would read the held amount as given back' do
        result = subject.call(order: order, canceler: user, refund_payments: true)

        expect(result).to be_failure
        expect(order.errors[:base]).to include(I18n.t('spree.refund_outcome_unknown'))
        expect(order.reload).not_to be_canceled
      end

      it 'still cancels when the money is kept' do
        expect(subject.call(order: order, canceler: user)).to be_success
        expect(order.reload).to be_canceled
      end
    end

    describe 'a payment whose capture or void is in flight' do
      let(:order) { spree_orders(:other_placed) }
      let!(:payment) { create_payment(response_code: 'BGS-4', order: order, amount: order.total, status: 'processing') }

      it 'refuses to cancel the order, since the provider may yet capture it' do
        result = subject.call(order: order, canceler: user)

        expect(result).to be_failure
        expect(order.errors[:base]).to include(I18n.t('spree.payment_requested_awaiting_provider'))
        expect(order.reload).not_to be_canceled
      end
    end

    describe 'a provider that answers a cancel later' do
      let(:order) { spree_orders(:other_placed) }

      before { payment.payment_method.update!(preferred_requested_mode: true) }

      context 'with an uncaptured payment' do
        let!(:payment) { create_payment(response_code: 'BGS-5', order: order, amount: order.total, status: 'pending') }

        it 'leaves the payment requested, waiting on the void' do
          subject.call(order: order, canceler: user)

          expect(payment.reload).to be_requested
          expect(payment.requested_action).to eq('void')
        end
      end

      context 'with a completed payment' do
        let!(:payment) do
          create_payment(response_code: 'BGS-6', order: order, amount: order.total, status: 'completed')
        end

        # A provider answers this only after recording the refund its outcome settles.
        it 'keeps the payment completed' do
          allow_any_instance_of(Spree::Gateway::Bogus).to receive(:cancel).and_return(Spree::PaymentResponse.new(true, 'Refund requested', {}, requested: true))

          subject.call(order: order, canceler: user)

          expect(payment.reload).to be_completed
        end
      end
    end

    describe 'a capped refund on an ordinary order' do
      it 'is refused rather than silently refunding everything' do
        result = subject.call(order: order, canceler: user, refund_payments: true, refund_amount: '25.00')

        expect(result).to be_failure
        expect(order.errors[:base].join).to include('shared')
        expect(order.reload).not_to be_canceled
      end
    end

    describe 'reason and note' do
      it 'records the canceler and leaves the reason unset when none is given' do
        result

        order.reload
        expect(order.cancel_reason).to be_nil
        expect(order.cancel_note).to be_nil
        expect(order.canceler).to eq(user)
      end

      context 'with a reason and note' do
        let(:reason) { Spree::OrderCancellationReason.create!(name: 'Order Cancellation Reason 1', store: order.store) }
        let(:result) do
          subject.call(order: order, canceler: user, reason: reason, note: 'Supplier let us down')
        end

        it 'records them on the order' do
          result

          order.reload
          expect(order.cancel_reason).to eq(reason)
          expect(order.cancel_note).to eq('Supplier let us down')
        end
      end

      context 'with a reason belonging to another store' do
        let(:reason) { Spree::OrderCancellationReason.create!(name: 'Order Cancellation Reason 2', store: spree_stores(:other)) }
        let(:result) do
          subject.call(order: order, canceler: user, reason: reason)
        end

        it 'refuses before anything is written' do
          expect(result).to be_failure
          expect(order.errors[:cancel_reason]).to be_present
          expect(order.reload.canceled_at).to be_nil
          expect(order.cancel_reason).to be_nil
        end
      end
    end
  end
end
