require 'spec_helper'

module Spree
  describe Spree::Order, type: :model do
    use_record_fixtures

    let(:order) { spree_orders(:empty).tap { |order| order.update!(total: 100) } }

    # The gateway approves a card by its number, which a stored one has not got.
    def valid_card
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: 'Spree Commerce',
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa'
      )
    end

    def pay_with_store_credit(amount, **attributes)
      Spree::Payment.create!(
        order: order,
        amount: amount,
        payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true, **attributes),
        source: Spree::StoreCredit.create!(customer: order.customer, amount: 150, currency: 'USD')
      )
    end

    context 'processing payments' do
      before do
        # So that Payment#purchase! is called during processing
        stub_store_preferences(capture_method: 'checkout')

        allow(order).to receive_message_chain(:line_items, :empty?).and_return(false)
      end

      it 'processes the checkout payment' do
        # The creation flow stores the gateway profile while the card number is
        # still in memory — row save alone no longer does.
        payment = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: valid_card,
          response_code: 'BGS-1',
          amount: 100,
          order: order
        ).tap(&:create_payment_profile)

        order.process_payments!
        order.update_statuses!
        expect(order.payment_state).to eq('paid')

        expect(payment.reload).to be_completed
      end

      context 'processes all checkout payments along with store credits', events: true do
        context 'with store credits payment method auto capture turned on' do
          it 'order should be paid' do
            store_credit = pay_with_store_credit(50)
            payment = Spree::Payment.create!(
              payment_method: spree_payment_methods(:credit_card),
              source: valid_card,
              response_code: 'BGS-2',
              amount: 50,
              order: order
            )

            expect(order).to receive(:unprocessed_payments).and_return([store_credit, payment]).at_least(:once)

            order.process_payments!
            order.update_statuses!
            expect(order.payment_state).to eq('paid')

            expect(payment).to be_completed
            expect(store_credit).to be_completed
          end
        end

        context 'with a store credit payment method captured manually' do
          let!(:payment) do
            Spree::Payment.create!(
              payment_method: spree_payment_methods(:credit_card),
              source: valid_card,
              response_code: 'BGS-3',
              order: order,
              amount: payment_amount
            ).tap(&:create_payment_profile)
          end
          let!(:store_credit_payment) do
            pay_with_store_credit(store_credit_amount, capture_method: 'manual')
          end

          before do
            order.process_payments!
            order.update_statuses!

            expect(payment.reload).to be_completed
            expect(store_credit_payment.reload).to be_pending
          end

          context 'order payment status should be partially paid' do
            let!(:payment_amount) { 70.00 }
            let!(:store_credit_amount) { 30.00 }

            it do
              expect(order.payment_status).to eq('partially_paid')
              expect(order.outstanding_balance).to eq(30.00)
            end
          end
        end
      end

      it 'does not go over total for order', events: true do
        payment_1 = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: valid_card,
          response_code: 'BGS-4',
          amount: 50,
          order: order
        )
        payment_2 = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: valid_card,
          response_code: 'BGS-5',
          amount: 50,
          order: order
        )
        payment_3 = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: valid_card,
          response_code: 'BGS-6',
          amount: 50,
          order: order
        )
        # Each create invalidates its predecessors; this spec wants three
        # live checkout payments, so restore them. The atomic claim reads
        # the database, and refuses invalid payments — the old machine let
        # these stale instances resurrect them, which is the race the claim
        # closes.
        Spree::Payment.where(id: [payment_1, payment_2, payment_3]).update_all(status: 'checkout')
        allow(order).to receive(:unprocessed_payments).and_return([payment_1, payment_2, payment_3])

        order.process_payments!
        order.update_statuses!
        expect(order.payment_state).to eq('paid')

        expect(payment_1).to be_completed
        expect(payment_2).to be_completed
        expect(payment_3).to be_checkout
      end

      it 'does not use failed payments' do
        payment_1 = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: valid_card,
          response_code: 'BGS-7',
          amount: 50,
          order: order
        )
        payment_2 = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: valid_card,
          response_code: 'BGS-8',
          amount: 50,
          status: 'failed',
          order: order
        )

        order.process_payments!

        expect(payment_1.reload).not_to be_checkout
        expect(payment_2.reload).to be_failed
      end
    end

    context 'ensure source attributes stick around' do
      # For the reason of this test, please see spree/spree_gateway#132
      it 'does not have inverse_of defined' do
        expect(Spree::Order.reflections['payments'].options[:inverse_of]).to be_nil
      end

      it 'keeps source attributes after updating' do
        store = spree_stores(:other)
        persisted_order = Spree::Order.create!(email: 'buyer@example.com', store: store)
        credit_card_payment_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 1')
        attributes = {
          payments_attributes: [
            {
              payment_method_id: credit_card_payment_method.id,
              source_attributes: {
                name: 'Ryan Bigg',
                number: '41111111111111111111',
                expiry: '01 / 15',
                verification_value: '123'
              }
            }
          ]
        }

        persisted_order.update(attributes)
        expect(persisted_order.unprocessed_payments.last.source.number).to be_present
      end
    end

    context '#outstanding_balance' do
      it 'returns positive amount when payment_total is less than total' do
        order.payment_total = 20.20
        order.total = 30.30
        expect(order.outstanding_balance).to eq(10.10)
      end

      it 'returns negative amount when payment_total is greater than total' do
        order.total = 8.20
        order.payment_total = 10.20
        expect(order.outstanding_balance).to be_within(0.001).of(-2.00)
      end

      # Refunds — whatever triggered them — are netted out of payment_total by
      # the totals workflow. One for goods that came back also settles what was
      # owed for them, so it is added back; one for nothing in return is owed
      # again.
      it 'owes nothing after a refund issued for a return' do
        order = spree_orders(:placed)
        calculator = order.fulfillments.first.delivery_method.calculator

        calculator.set_preference(:amount, order.fulfillments.first.cost)
        calculator.save!

        order.payments << Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-9',
          status: :completed,
          order: order,
          amount: order.total
        )
        fulfillment_item = order.fulfillment_items.first
        return_record = Spree::Return.create!(
          order: order,
          stock_location: spree_stock_locations(:warehouse),
          status: 'received',
          approved_at: 1.day.ago,
          received_at: Time.current,
          return_line_items: [Spree::ReturnLineItem.new(
            fulfillment_item: fulfillment_item,
            line_item: fulfillment_item.line_item,
            variant: fulfillment_item.variant,
            quantity: 1,
            received_quantity: 1
          )]
        )

        Spree::Refund.create!(
          transaction_id: 'refund-1',
          reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
          status: 'completed',
          amount: 10,
          payment: order.payments.first,
          originator: return_record
        )
        order.recalculate_totals!

        expect(order.outstanding_balance).to eq 0
      end

      it 'owes again what a manual refund handed back' do
        order = spree_orders(:placed)
        calculator = order.fulfillments.first.delivery_method.calculator

        calculator.set_preference(:amount, order.fulfillments.first.cost)
        calculator.save!

        order.payments << Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-10',
          status: :completed,
          order: order,
          amount: order.total
        )

        Spree::Refund.create!(
          transaction_id: 'refund-2',
          reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
          status: 'completed',
          amount: 10,
          payment: order.payments.first
        )
        order.recalculate_totals!

        expect(order.outstanding_balance).to eq 10
      end
    end
  end
end
