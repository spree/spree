require 'spec_helper'

module Spree
  describe OrderUpdater, type: :model do
    use_record_fixtures

    let(:order) { spree_orders(:empty) }
    let(:updater) { order.updater }

    before { allow(Spree::Deprecation).to receive(:warn) }

    def create_fulfillment(**attributes)
      Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse), cost: 100, **attributes)
    end

    context 'order totals' do
      before do
        Array.new(2) { Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, order: order, price: 10) }
        order.reload
        order.recalculate_totals!
      end

      it 'updates payment totals' do
        payment = Spree::Payment.create!(
          order: order,
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-5',
          amount: 20,
          status: 'completed'
        )
        Spree::Refund.create!(
          payment: payment,
          transaction_id: 'refund-1',
          reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
          status: 'completed',
          amount: 5
        )
        order.updater.update_payment_total
        expect(order.payment_total).to eq(15)
      end

      it 'update item total' do
        updater.update_item_total
        expect(order.item_total).to eq(20)
      end

      it 'update shipment total' do
        create_fulfillment(cost: 10)
        order.reload
        updater.update_shipment_total
        expect(order.delivery_total).to eq(10)
      end

      context 'with order promotion followed by line item addition' do
        let(:promotion) { Spree::Promotion.create!(code: 'CODE-1', starts_at: 1.hour.ago, name: '10% off') }
        let(:calculator) { Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10) }

        let(:promotion_action) do
          Promotion::Actions::CreateAdjustment.create!(calculator: calculator,
                                                       promotion: promotion)
        end

        before do
          updater.update
          promotion_action
          order.promotions << promotion
          Spree::LineItem.create!(
            quantity: 1,
            order: order,
            price: 10,
            variant: spree_variants(:shirt)
          ) # in addition to the two already created
          order.reload
          updater.update
        end

        it 'updates promotion total' do
          expect(order.discount_total).to eq(-3)
        end
      end

      it 'update order adjustments' do
        # Tax is provider-written, and the provider comes from the order's own
        # market since 6.0; stub it so the synthetic tax line survives.
        allow(order).to receive(:tax_provider).and_return(instance_double(Spree::TaxProvider::Internal, estimate: nil))

        line_item = order.line_items.first
        Spree::Discount.create!(label: 'Discount', order: order, line_item: line_item, amount: -2.50, kind: 'manual')
        Spree::Fee.create!(label: 'Handling fee', order: order, amount: 5, kind: 'handling')
        Spree::TaxLine.create!(
          rate: 0.05,
          label: 'Tax 5%',
          provider_id: 'internal',
          order: order,
          line_item: line_item,
          amount: 0.05,
          included: false
        )

        updater.update_adjustment_total
        expect(order.adjustment_total).to eq(2.55)
        expect(order.additional_tax_total).to eq(0.05)
        expect(order.fee_total).to eq(5)
        expect(order.discount_total).to eq(0)
      end
    end

    describe '#recalculate_totals!' do
      it 'updates item count' do
        Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:shirt))
        Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: spree_variants(:cap))

        order.recalculate_totals!

        expect(order.total_quantity).to eq(2)
      end
    end

    # The status shims delegate to Spree::Orders::UpdateStatuses, the sole
    # writer of fulfillment_status — so these run against real fulfillments.
    context 'updating shipment state' do
      # Fulfillment#determine_state re-derives each state from the order, so
      # these need a placed order for the statuses set below to survive.
      let(:order) { spree_orders(:placed) }

      before { order.fulfillments.destroy_all }

      it 'is backordered' do
        create_fulfillment(status: 'unfulfilled')
        allow(order).to receive(:backordered?).and_return(true)

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('backorder')
      end

      it 'is nil' do
        updater.update_shipment_state

        expect(order.fulfillment_status).to be_nil
      end

      %w(unfulfilled fulfilled delivered).each do |status|
        it "is #{status}" do
          create_fulfillment(status: status)

          updater.update_shipment_state

          expect(order.fulfillment_status).to eq(status)
        end
      end

      # Payment no longer enters into it: an unpaid order's fulfillment reads
      # unfulfilled, exactly like a paid one's.
      it 'does not depend on whether the order is paid' do
        create_fulfillment(status: 'unfulfilled')
        allow(order).to receive(:paid?).and_return(false)

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('unfulfilled')
      end

      it 'is partial when some parcels went out and others did not' do
        create_fulfillment(status: 'unfulfilled')
        create_fulfillment(status: 'fulfilled')

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('partial')
      end

      it 'is partial while some parcels are delivered and others are not' do
        create_fulfillment(status: 'delivered')
        create_fulfillment(status: 'unfulfilled')

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('partial')
      end

      # A recalled parcel should not describe an order whose other parcel is
      # still on its way.
      it 'ignores canceled fulfillments when others are live' do
        create_fulfillment(status: 'canceled')
        create_fulfillment(status: 'unfulfilled')

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('unfulfilled')
      end

      # Every parcel recalled on a placed order: the goods are still owed and
      # a new fulfillment is how they go out, so it reads as work remaining.
      it 'reads unfulfilled when every fulfillment is canceled but the order is not' do
        create_fulfillment(status: 'canceled')

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('unfulfilled')
      end

      it 'is canceled when every fulfillment is and so is the order' do
        create_fulfillment(status: 'canceled')
        order.update_columns(status: 'canceled')

        updater.update_shipment_state

        expect(order.fulfillment_status).to eq('canceled')
      end
    end

    # The status shims delegate to Spree::Orders::UpdateStatuses, the sole
    # writer of payment_status — so these run against real payments and use
    # its vocabulary (none/authorized/partially_paid/paid/refunded/voided),
    # not the legacy balance_due/credit_owed/void names.
    context 'updating payment state' do
      let(:order) { spree_orders(:draft) }
      let(:order_total) { order.total }

      it 'is none when there are no payments' do
        updater.update_payment_state

        expect(order.payment_state).to eq('none')
      end

      it 'is authorized when a payment is only pending' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-1',
          order: order,
          amount: order_total,
          status: 'pending'
        )

        updater.update_payment_state

        expect(order.payment_state).to eq('authorized')
      end

      context 'order total is greater than payment total' do
        it 'is partially_paid' do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-2',
            order: order,
            amount: order_total - 1,
            status: 'completed'
          )

          updater.update_payment_state

          expect(order.payment_state).to eq('partially_paid')
        end
      end

      context 'order total equals payment total' do
        it 'is paid' do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-3',
            order: order,
            amount: order_total,
            status: 'completed'
          )

          updater.update_payment_state

          expect(order.payment_state).to eq('paid')
        end
      end

      # A refund paid as store credit writes no Spree::Refund row, so an order
      # settled that way used to read `paid` on money already given back.
      context 'refunded to store credit' do
        before do
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-4',
            order: order,
            amount: order_total,
            status: 'completed'
          )
        end

        it 'is partially_refunded when part of it came back as credit' do
          Spree::StoreCredit.create!(currency: 'USD', refunded_order: order, store: order.store, customer: order.customer, amount: order_total - 1)

          updater.update_payment_state

          expect(order.payment_state).to eq('partially_refunded')
        end

        it 'is refunded when all of it came back as credit' do
          Spree::StoreCredit.create!(currency: 'USD', refunded_order: order, store: order.store, customer: order.customer, amount: order_total)

          updater.update_payment_state

          expect(order.payment_state).to eq('refunded')
        end

        it 'ignores credit that settles no order' do
          Spree::StoreCredit.create!(
            currency: 'USD',
            created_by: spree_admin_users(:admin),
            store: order.store,
            customer: order.customer,
            amount: order_total
          )

          updater.update_payment_state

          expect(order.payment_state).to eq('paid')
        end
      end

      context 'order is canceled' do
        before { order.update_columns(status: 'canceled') }

        context 'and is still unpaid' do
          it 'is none' do
            updater.update_payment_state

            expect(order.payment_state).to eq('none')
          end
        end

        context 'and payment is refunded' do
          it 'is voided' do
            payment = Spree::Payment.create!(
              payment_method: spree_payment_methods(:credit_card),
              source: spree_credit_cards(:ready_to_ship),
              response_code: 'BGS-5',
              order: order,
              amount: order_total,
              status: 'completed'
            )
            Spree::Refund.create!(
              transaction_id: 'refund-1',
              reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
              status: 'completed',
              payment: payment,
              amount: order_total
            )

            updater.update_payment_state

            expect(order.payment_state).to eq('voided')
          end
        end
      end
    end

    shared_context 'with original shipping method gone backend only' do
      before do
        order.fulfillments.first.delivery_method.update(storefront_visible: false)
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
        ) # create a storefront-visible shipping method
      end
    end

    context 'completed order' do
      before { order.update(completed_at: Time.current) }

      describe '#update' do
        it 'delegates to the RecalculateTotals workflow with a deprecation warning' do
          expect(Spree::Deprecation).to receive(:warn).with(/updater#update is deprecated/i)
          expect(Spree::Carts::RecalculateTotals).to receive(:call).with(cart: order).and_call_original
          updater.update
        end
      end

      describe '#update_shipments' do
        let(:shipment) { create_fulfillment }
        let(:shipments) { [shipment] }

        it 'updates each shipment' do
          allow(order).to receive_messages fulfillments: shipments

          expect(shipment).to receive(:update!).with(order)
          updater.update_shipments
        end

        it 'refreshes shipment rates' do
          allow(order).to receive_messages fulfillments: shipments

          expect(shipment).to receive(:refresh_rates)
          updater.update_shipments
        end

        it 'updates the shipment amount' do
          allow(order).to receive_messages fulfillments: shipments

          expect(shipment).to receive(:update_amounts)
          updater.update_shipments
        end

        context 'refresh rates' do
          include_context 'with original shipping method gone backend only'
          let(:order) { spree_orders(:placed) }

          it 'keeps the original delivery method' do
            expect { updater.update_shipments }.not_to change { order.fulfillments.first.delivery_method }
          end
        end
      end
    end

    context 'incomplete order' do
      it 'doesnt update statuses' do
        expect(updater).not_to receive(:update_statuses)
        updater.update
      end

      describe '#update_shipments' do
        include_context 'with original shipping method gone backend only'
        let(:order) { spree_carts(:ready_for_delivery) }

        it 'resets shipping method to a storefront-visible one' do
          Spree::OrderUpdater.new(order).update_shipments
          expect(order.fulfillments.first.delivery_method).to eq Spree::DeliveryMethod.find_by(storefront_visible: true)
        end
      end
    end
  end
end
