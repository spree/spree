require 'spec_helper'

module Spree
  RSpec.describe Carts::RecalculateTotals do
    use_record_fixtures

    let(:store) { @default_store }

    describe 'live records' do
      let(:order) { spree_orders(:draft_pair) }

      it 'recomputes item count and money totals from the rows and persists them' do
        order.update_columns(item_total: 0, total_quantity: 0, total: 0)

        result = described_class.call(cart: order)

        expect(result).to be_success
        order.reload
        expect(order.total_quantity).to eq(2)
        expect(order.item_total).to eq(20)
        expect(order.total).to eq(order.item_total + order.delivery_total + order.adjustment_total)
      end

      context 'rounding conformance across currencies' do
        def priced_order(currency, price, quantity)
          order = spree_orders(:draft)
          order.update_columns(currency: currency)
          order.line_items.first.update_columns(currency: currency, price: BigDecimal(price), quantity: quantity)
          described_class.call(cart: order.reload)
          order.reload
        end

        it 'keeps a dinar total to the thousandth' do
          order = priced_order('KWD', '1.505', 3)

          expect(order.item_total).to eq(BigDecimal('4.515'))
        end

        it 'holds a dong total above one hundred million' do
          order = priced_order('VND', '150000000', 2)

          expect(order.item_total).to eq(BigDecimal('300000000'))
        end

        it 'rounds a line priced below the cent to whole cents' do
          order = priced_order('USD', '0.0125', 3)

          expect(order.item_total).to eq(BigDecimal('0.04'))
        end

        it 'keeps a sub-cent unit price exact when the quantity makes it whole' do
          order = priced_order('USD', '0.0125', 1000)

          expect(order.line_items.first.price).to eq(BigDecimal('0.0125'))
          expect(order.item_total).to eq(BigDecimal('12.5'))
        end

        it 'rounds a yen total to whole yen' do
          order = priced_order('JPY', '100.5', 1)

          expect(order.item_total).to eq(BigDecimal('101'))
        end
      end

      it 'nets refunds out of the payment total' do
        order = spree_orders(:placed)
        payment = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-1',
          order: order,
          amount: order.total,
          status: 'completed'
        )
        Spree::Refund.create!(
          transaction_id: 'refund-1',
          reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
          status: 'completed',
          payment: payment,
          amount: 5
        )

        described_class.call(cart: order)

        expect(order.reload.payment_total).to eq(payment.amount - 5)
      end

      it 'nets out only refunds the provider completed' do
        order = spree_orders(:placed)
        payment = Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-2',
          order: order,
          amount: order.total,
          status: 'completed'
        )
        Spree::Refund.create!(
          transaction_id: 'refund-2',
          reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
          status: 'completed',
          payment: payment,
          amount: 5
        )
        Spree::Refund.create!(
          transaction_id: 'refund-3',
          reason: Spree::RefundReason.create!(name: 'Goodwill 3'),
          status: 'requested',
          payment: payment,
          amount: 2
        )
        Spree::Refund.create!(
          transaction_id: 'refund-4',
          reason: Spree::RefundReason.create!(name: 'Goodwill 4'),
          status: 'failed',
          failure_reason: 'Refused by the provider',
          payment: payment,
          amount: 1
        )

        described_class.call(cart: order)

        expect(order.reload.payment_total).to eq(payment.amount - 5)
      end

      it 'leaves the derived statuses alone, so a stale instance cannot undo them' do
        order = spree_orders(:placed)
        Spree::Order.where(id: order.id).update_all(payment_status: 'refunded', fulfillment_status: 'fulfilled')
        order.send(:write_attribute, :payment_status, 'paid')
        order.send(:write_attribute, :fulfillment_status, 'pending')

        described_class.call(cart: order)

        order.reload
        expect(order.payment_status).to eq('refunded')
        expect(order.fulfillment_status).to eq('fulfilled')
      end
    end

    describe 'the completed-order money freeze' do
      let(:order) { spree_orders(:placed) }

      it 'never regenerates typed rows but re-sums them (the post-placement resum path)' do
        # The order's own provider, not the global default — selection is
        # per-market since 6.0, so stubbing the global would assert nothing.
        provider = instance_double(Spree::TaxProvider::Internal)
        allow(order).to receive(:tax_provider).and_return(provider)
        expect(provider).not_to receive(:estimate)

        line_item = order.line_items.first
        order.discounts.create!(line_item: line_item, label: 'Manual', amount: -3,
                                kind: 'manual', value: 3, value_type: 'flat')

        expect { described_class.call(cart: order) }
          .to change { order.reload.discount_total }.by(0).and change { order.reload.adjustment_total }.by(-3)
      end

      # Tax given back on a return is not tax charged: claims and exchanges
      # re-sum the order after settling, and a credit row counted here would
      # raise the order's total by the very tax it refunded.
      it 'leaves the tax a return gave back out of the order' do
        line_item = order.line_items.first
        Spree::TaxLine.create!(
          rate: 0.05,
          label: 'Tax 5%',
          provider_id: 'internal',
          order: order,
          line_item: line_item,
          amount: 3
        )
        described_class.call(cart: order)
        return_line = Spree::ReturnLineItem.new(
          fulfillment_item: order.fulfillment_items.first,
          line_item: line_item,
          variant: line_item.variant,
          quantity: 1
        )
        Spree::Return.create!(
          order: order,
          store: order.store,
          stock_location: spree_stock_locations(:warehouse),
          return_line_items: [return_line]
        )

        expect do
          Spree::TaxLine.create!(
            rate: 0.05,
            label: 'Tax 5%',
            provider_id: 'internal',
            order: order,
            line_item: nil,
            return_line_item: return_line,
            credit: true,
            amount: 3
          )
          described_class.call(cart: order)
        end.not_to(change { [order.reload.additional_tax_total, order.total, line_item.reload.additional_tax_total] })
        expect(order.additional_tax_total).to eq(3)
      end

      # A commission settles between the platform and the seller, so the
      # columns report it beside what the shopper owes and never inside it.
      # The fee and its tax stay apart because the tax is separately
      # reportable on both sides of that supply.
      it 're-sums the commission lines without charging them to the customer' do
        seller = spree_sellers(:northwind)
        Spree::CommissionLine.create!(order: order, seller: seller,
                                      line_item: order.line_items.first,
                                      kind: 'percentage', rate: 10, currency: 'USD',
                                      amount: 8, tax_amount: 2, total: 10)
        order.update_columns(commission_amount_total: 0, commission_tax_total: 0,
                             commission_total: 0)

        total_before = order.total
        adjustment_before = order.adjustment_total

        described_class.call(cart: order)

        order.reload
        expect(order).to have_attributes(commission_amount_total: 8,
                                         commission_tax_total: 2,
                                         commission_total: 10)
        expect(order.total).to eq(total_before)
        expect(order.adjustment_total).to eq(adjustment_before)
      end

      it 'reports no commission on an order nobody was charged for' do
        order.update_columns(commission_amount_total: 9, commission_tax_total: 90,
                             commission_total: 99)

        described_class.call(cart: order)

        expect(order.reload).to have_attributes(commission_amount_total: 0,
                                                commission_tax_total: 0,
                                                commission_total: 0)
      end
    end

    describe 'carts' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.line_items.sole.update!(price: 15) } }

      it 'recomputes cart totals through the same flow' do
        cart.update_columns(item_total: 0, total: 0, total_quantity: 0)

        described_class.call(cart: cart)

        cart.reload
        expect(cart.item_total).to eq(15)
        expect(cart.total_quantity).to eq(1)
        expect(cart.total).to eq(cart.item_total + cart.delivery_total + cart.adjustment_total)
      end

      # A cart has no commission_lines association at all, so the guard in
      # refresh_commission_totals is what stops the re-sum raising here.
      it 'recalculates without reaching for commission a cart cannot have' do
        expect(cart).not_to respond_to(:commission_lines)

        expect { described_class.call(cart: cart) }.not_to raise_error
        expect(described_class.call(cart: cart)).to be_success
      end

      # Totals move without the items changing (delivery, a coupon, tax), and
      # nothing else resizes the card's payment to follow them.
      context 'with a gift card paying towards it' do
        let(:gift_card) { Spree::GiftCard.create!(amount: 100, store: store) }
        let(:line_item) { cart.line_items.first }
        let(:gift_card_payment) { cart.reload.payments.store_credits.checkout.first }

        before do
          Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true)
          cart.apply_gift_card(gift_card)
        end

        it 'grows the gift card payment when the total rises' do
          line_item.update_column(:price, 25)

          described_class.call(cart: cart)

          expect(gift_card_payment.amount).to eq(cart.reload.total)
          expect(gift_card.reload.amount_used).to eq(cart.total)
        end

        it 'shrinks it and returns the difference to the card when the total falls' do
          line_item.update_column(:price, 5)

          described_class.call(cart: cart)

          expect(gift_card_payment.amount).to eq(cart.reload.total)
          expect(gift_card.reload.amount_used).to eq(cart.total)
        end

        it 'releases the card and restores its balance when nothing is left to pay' do
          line_item.update_column(:price, 0)

          described_class.call(cart: cart)

          expect(cart.reload.gift_card).to be_nil
          expect(cart.payments.store_credits.checkout).to be_empty
          expect(gift_card.reload.amount_used).to eq(0)
        end

        it 'draws no more from a card that has expired since it was applied' do
          paid = gift_card_payment.amount
          gift_card.update_column(:expires_at, 1.day.ago)
          line_item.update_column(:price, 25)

          described_class.call(cart: cart)

          expect(gift_card_payment.reload.amount).to eq(paid)
          expect(gift_card.reload.amount_used).to eq(paid)
        end

        it 'keeps what the card already pays when its amount is lowered below that' do
          paid = gift_card_payment.amount
          gift_card.update_column(:amount, 1)
          line_item.update_column(:price, 25)

          described_class.call(cart: cart)

          expect(gift_card_payment.reload.amount).to eq(paid)
        end

        it 'leaves a resized payment that completion can still take' do
          line_item.update_column(:price, 25)
          described_class.call(cart: cart)

          Spree.payment_process_workflow.call(payment: gift_card_payment, action: :purchase)

          expect(gift_card_payment.reload).to be_completed
        end
      end

      # A merchant can switch a market's tax engine while carts are open. Each
      # engine replaces only its own rows, so the previous engine's must not
      # stay behind and keep counting towards the cart's total.
      context 'when the market switches to another tax provider' do
        let(:line_item) { cart.line_items.first }
        let(:market) do
          Spree::Market.create!(
            countries: [Spree::Country.by_iso('FR')],
            name: 'Market 1',
            currency: 'USD',
            default_locale: 'en',
            store: store
          )
        end

        # Like a provider with no connected integration: it sweeps its own rows
        # and writes none.
        before do
          stub_const('SpecSilentTaxProvider', Class.new(Spree::TaxProvider::Base) do
            def estimate(owner, _items = nil, **)
              owner.tax_lines.where(provider_id: self.class.api_type).delete_all
            end
          end)
          Spree.tax_providers << SpecSilentTaxProvider

          cart.update_column(:market_id, market.id)
          Spree::TaxRate.create!(
            name: 'Tax Rate 1',
            store: store,
            country_code: cart.reload.tax_country.iso,
            amount: 0.07,
            tax_category: line_item.tax_category
          )
          described_class.call(cart: cart)
          expect(cart.tax_lines.where(provider_id: 'internal')).to exist

          market.update!(tax_provider: 'SpecSilentTaxProvider')
          cart.reload
        end

        after { Spree.tax_providers.delete(SpecSilentTaxProvider) }

        it 'drops the previous provider rows when the new one writes none' do
          line_item.update!(quantity: 2)

          described_class.call(cart: cart)

          cart.reload
          expect(cart.tax_lines).to be_empty
          expect(cart.tax_total).to eq(0)
          expect(cart.total).to eq(cart.item_total + cart.delivery_total)
          expect(line_item.reload.additional_tax_total + line_item.included_tax_total).to eq(0)
        end

        # A landed-cost provider writes the import VAT on a duty itself, so that
        # row belongs to no market provider and must survive the switch.
        it 'keeps the tax another provider wrote on a customs duty' do
          duty = Spree::Fee.create!(amount: 5, order: nil, cart: cart, kind: 'duty', label: 'Import duty')
          Spree::TaxLine.create!(
            amount: 1,
            rate: 0.05,
            label: 'Tax 5%',
            line_item: nil,
            order: nil,
            cart: cart,
            fee: duty,
            provider_id: 'landed_cost'
          )

          described_class.call(cart: cart)

          expect(cart.tax_lines.reload.pluck(:provider_id)).to eq(['landed_cost'])
        end

        # The previous market provider's tax on a duty is as stale as its tax on
        # anything else.
        it 'drops the tax the previous market provider wrote on a customs duty' do
          duty = Spree::Fee.create!(amount: 5, order: nil, cart: cart, kind: 'duty', label: 'Import duty')
          Spree::TaxLine.create!(
            amount: 1,
            rate: 0.05,
            label: 'Tax 5%',
            line_item: nil,
            order: nil,
            cart: cart,
            fee: duty,
            provider_id: 'internal'
          )

          described_class.call(cart: cart)

          expect(cart.tax_lines.reload).to be_empty
        end

        # The rows the totals were last summed from stay until the new provider
        # has actually answered.
        it 'keeps the previous provider rows when the new one cannot be reached' do
          allow_any_instance_of(SpecSilentTaxProvider).to receive(:estimate).
            and_raise(Spree::Tax::ProviderUnavailable)

          expect { described_class.call(cart: cart) }.to raise_error(Spree::Tax::ProviderUnavailable)

          expect(cart.tax_lines.reload.pluck(:provider_id)).to all(eq('internal'))
          expect(cart.tax_lines).to exist
        end
      end
    end
  end
end
