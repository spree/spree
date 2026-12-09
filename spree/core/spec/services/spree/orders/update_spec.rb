require 'spec_helper'

module Spree
  RSpec.describe Orders::Update do
    let(:store) { @default_store }
    let(:user) { create(:user) }
    let(:product) { create(:product_in_stock) }
    let(:variant) { product.default_variant }

    # Real shipping setup so Stock::Coordinator can produce shipments
    # for the rebuild flows.
    let(:country) { @default_country }
    let(:state)   { country.states.first || create(:state, country: country) }
    let(:other_country) { create(:country) }
    let(:other_state)   { create(:state, country: other_country) }
    let!(:zone)   { create(:zone) }
    let!(:other_zone)  { create(:zone) }
    let!(:shipping_method) do
      create(:delivery_method).tap do |sm|
        sm.calculator.preferred_amount = 5
        sm.calculator.save
      end
    end
    let!(:stock_location) { Spree::StockLocation.first || create(:stock_location, country: country, state: state) }

    let(:order) { create(:order, customer: user, store: store) }

    describe '#call' do
      subject { described_class.call(order: order, params: params) }

      context 'with a channel from another store' do
        let(:params) { { channel_id: create(:channel, store: create(:store)).prefixed_id } }

        it 'refuses it' do
          expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
        end
      end

      context 'with empty params' do
        let(:params) { {} }

        it 'returns success' do
          expect(subject).to be_success
        end
      end

      context 'moving a draft to a market with another currency' do
        let!(:eur_market) { create(:market, :eu, store: store, supported_locales: 'en') }
        let!(:gbp_market) { create(:market, name: 'United Kingdom', currency: 'GBP', default_locale: 'en', store: store) }
        let(:order) { create(:order, customer: user, store: store, market: eur_market, currency: 'EUR', locale: 'en') }
        let!(:line_item) { create(:line_item, order: order, variant: variant, currency: 'EUR', price: 20) }
        let(:params) { { market_id: gbp_market.prefixed_id } }

        before do
          variant.set_price('EUR', 20)
          variant.set_price('GBP', 17)
        end

        it "takes the market's currency and reprices the lines in it" do
          expect(subject).to be_success

          order.reload
          expect(order.market).to eq(gbp_market)
          expect(order.currency).to eq('GBP')
          expect(line_item.reload).to have_attributes(currency: 'GBP', price: 17)
          expect(order.item_total).to eq(17)
        end

        it "switches to the market's default language when the current one is not spoken there" do
          order.update_column(:locale, 'de')

          expect(subject).to be_success
          expect(order.reload.locale).to eq('en')
        end

        context 'with a currency the market does not use' do
          let(:params) { { market_id: gbp_market.prefixed_id, currency: 'EUR' } }

          it 'refuses the change, as creating the order would' do
            expect(subject).to be_failure
            expect(order.errors[:currency]).to include(I18n.t('spree.currency_does_not_match_market', currency: 'GBP'))
            expect(order.reload).to have_attributes(market: eur_market, currency: 'EUR')
            expect(line_item.reload).to have_attributes(currency: 'EUR', price: 20)
          end
        end

        context 'with a language the market does not speak' do
          let(:params) { { market_id: gbp_market.prefixed_id, locale: 'de' } }

          it 'refuses the change' do
            expect(subject).to be_failure
            expect(order.errors[:locale]).to include(I18n.t('spree.locale_not_supported_by_market'))
            expect(order.reload.market).to eq(eur_market)
          end
        end

        context 'when the order is placed' do
          before { order.update_columns(status: 'placed', completed_at: Time.current) }

          it 'refuses a move to another market' do
            expect(subject).to be_failure
            expect(order.errors.of_kind?(:market_id, :cannot_change_once_placed)).to be(true)
            expect(order.reload).to have_attributes(market: eur_market, currency: 'EUR')
            expect(line_item.reload.price).to eq(20)
          end

          it 'refuses a currency change' do
            result = described_class.call(order: order, params: { currency: 'GBP' })

            expect(result).to be_failure
            expect(order.errors.of_kind?(:currency, :cannot_change_once_placed)).to be(true)
            expect(order.reload).to have_attributes(market: eur_market, currency: 'EUR')
            expect(line_item.reload).to have_attributes(currency: 'EUR', price: 20)
          end
        end

        context 'changing the currency alone' do
          let(:params) { { currency: 'GBP' } }

          it 'moves the draft to the market selling it and reprices the lines' do
            expect(subject).to be_success

            order.reload
            expect(order).to have_attributes(market: gbp_market, currency: 'GBP')
            expect(line_item.reload).to have_attributes(currency: 'GBP', price: 17)
          end

          it "switches to the new market's default language when the current one is not spoken there" do
            order.update_column(:locale, 'de')

            expect(subject).to be_success
            expect(order.reload).to have_attributes(market: gbp_market, locale: 'en')
          end
        end

        context 'with the current market named and another currency' do
          let(:params) { { market_id: eur_market.prefixed_id, currency: 'GBP' } }

          it 'keeps the named market and refuses the currency' do
            expect(subject).to be_failure
            expect(order.errors[:currency]).to include(I18n.t('spree.currency_does_not_match_market', currency: 'EUR'))
            expect(order.reload).to have_attributes(market: eur_market, currency: 'EUR')
          end
        end

        context 'changing the language alone to one the market does not speak' do
          let(:params) { { locale: 'fr' } }

          it 'refuses the change' do
            expect(subject).to be_failure
            expect(order.errors[:locale]).to include(I18n.t('spree.locale_not_supported_by_market'))
            expect(order.reload.locale).to eq('en')
          end
        end

        context 'clearing the market' do
          let(:params) { { market_id: nil } }

          it 'falls back to the default market and takes its currency' do
            default_market = store.default_market
            expect(subject).to be_success
            expect(order.reload).to have_attributes(market: default_market, currency: default_market.currency)
          end
        end

        context 'when the new market has a price list' do
          let(:price_list) { create(:price_list, :active, store: store) }

          before do
            create(:market_price_rule, price_list: price_list, market_ids: [gbp_market.id])
            create(:price, variant: variant, currency: 'GBP', amount: 15, price_list: price_list)
          end

          it 'prices the lines as the market sells them' do
            expect(subject).to be_success
            expect(line_item.reload).to have_attributes(currency: 'GBP', price: 15, price_list_id: price_list.id)
          end
        end

        context 'when only a price list of the new market prices the line' do
          let(:price_list) { create(:price_list, :active, store: store) }

          before do
            variant.prices.base_prices.where(currency: 'GBP').delete_all
            create(:market_price_rule, price_list: price_list, market_ids: [gbp_market.id])
            create(:price, variant: variant, currency: 'GBP', amount: 15, price_list: price_list)
          end

          it 'moves the draft and keeps the line at that price' do
            expect(subject).to be_success
            expect(order.reload.currency).to eq('GBP')
            expect(line_item.reload).to have_attributes(currency: 'GBP', price: 15, price_list_id: price_list.id)
          end
        end

        context 'with store credit applied' do
          let!(:store_credit) { create(:store_credit, customer: user, store: store, amount: 5, currency: 'EUR') }

          before do
            create(:store_credit_payment_method, store: store)
            order.recalculate_totals!
            expect(Spree::StoreCredits::Apply.call(order: order)).to be_success
          end

          it 'refuses the move, as nothing converts what was taken in the old currency' do
            expect(subject).to be_failure
            expect(order.errors.of_kind?(:currency, :cannot_change_with_payments)).to be(true)
            expect(order.reload).to have_attributes(market: eur_market, currency: 'EUR')
            expect(order.payments.store_credits.valid.sum(:amount)).to eq(5)
          end
        end

        context 'with a line the new currency has no price for' do
          let(:unpriced) { create(:variant) }
          let!(:unpriced_line) { create(:line_item, order: order, variant: unpriced, currency: 'EUR', price: 9) }

          before do
            unpriced.set_price('EUR', 9)
            unpriced.prices.where(currency: 'GBP').delete_all
          end

          it 'refuses the move rather than dropping the line' do
            expect(subject).to be_failure
            expect(subject.error.to_s).to include(I18n.t('spree.cart_line_item.currency_unavailable', li_name: unpriced_line.name, currency: 'GBP'))
            expect(order.reload).to have_attributes(market: eur_market, currency: 'EUR')
            expect(order.line_items.count).to eq(2)
          end
        end

        context 'with a negotiated line price' do
          before { line_item.update_columns(price: 12, price_source: Spree::LineItem::MANUAL_PRICE_SOURCE) }

          it 'returns the line to catalog pricing in the new currency' do
            expect(subject).to be_success
            expect(line_item.reload).to have_attributes(currency: 'GBP', price: 17)
            expect(line_item).not_to be_manual_price
          end
        end
      end

      context 'moving a draft to another customer' do
        let(:other_customer) { create(:user) }
        let(:order) { create(:order_with_totals, customer: user, store: store, line_items_price: 90) }
        let(:params) { { customer_id: other_customer.id } }

        before { order.update_column(:total, 90) }

        context "with the first customer's store credit applied" do
          let!(:store_credit) { create(:store_credit, customer: user, store: store, amount: 15, currency: order.currency) }

          before do
            create(:store_credit_payment_method, store: store)
            expect(Spree::StoreCredits::Apply.call(order: order)).to be_success
          end

          it 'takes the store credit payment off the order' do
            expect(subject).to be_success

            order.reload
            expect(order.customer).to eq(other_customer)
            expect(order.payments.store_credits.valid).to be_empty
            expect(order.total_applied_store_credit).to eq(0)
            expect(store_credit.reload.amount_remaining).to eq(15)
          end

          it 'keeps the payment when the same customer is sent again' do
            described_class.call(order: order, params: { customer_id: user.id })

            expect(order.reload.payments.store_credits.valid.sum(:amount)).to eq(15)
          end

          it 'refuses the change once the credit has been taken' do
            order.payments.store_credits.update_all(status: 'completed')

            expect(subject).to be_failure
            expect(subject.error.to_s).to include('Refund or void that payment')
            expect(order.reload.customer).to eq(user)
          end

          it 'leaves a placed order alone' do
            order.update_column(:completed_at, Time.current)

            expect(subject).to be_success
            expect(order.reload.payments.store_credits.valid.sum(:amount)).to eq(15)
          end
        end

        context 'with a gift card issued to the first customer applied' do
          let(:gift_card) { create(:gift_card, customer: user, store: store, amount: 25, currency: order.currency) }

          before { expect(Spree::GiftCards::Apply.call(gift_card: gift_card, order: order)).to be_success }

          it 'takes the gift card off the order and restores its balance' do
            expect(subject).to be_success

            order.reload
            expect(order.gift_card).to be_nil
            expect(order.payments.store_credits.valid).to be_empty
            expect(gift_card.reload.amount_remaining).to eq(25)
          end

          it 'refuses the change once the gift card payment has been taken' do
            order.payments.store_credits.update_all(status: 'completed')

            expect(subject).to be_failure
            expect(subject.error.to_s).to include('Refund or void that payment')
            expect(order.reload.customer).to eq(user)
            expect(order.gift_card).to eq(gift_card)
          end
        end

        context 'with a gift card issued to no one applied' do
          let(:gift_card) { create(:gift_card, store: store, amount: 25, currency: order.currency) }

          before { expect(Spree::GiftCards::Apply.call(gift_card: gift_card, order: order)).to be_success }

          it 'keeps the gift card on the order' do
            expect(subject).to be_success

            order.reload
            expect(order.gift_card).to eq(gift_card)
            expect(order.payments.store_credits.valid.sum(:amount)).to eq(25)
          end
        end
      end

      context 'updating scalar attributes' do
        let(:params) { { email: 'new@example.com', customer_note: 'Leave at door' } }

        it 'updates the order' do
          expect(subject).to be_success
          order.reload
          expect(order.email).to eq('new@example.com')
          expect(order.customer_note).to eq('Leave at door')
        end
      end

      context 'with items array' do
        let(:params) do
          { items: [{ variant_id: variant.prefixed_id, quantity: 2 }] }
        end

        it 'creates the line item' do
          expect(subject).to be_success
          order.reload
          expect(order.line_items.find_by(variant: variant).quantity).to eq(2)
        end
      end

      context 'with both attributes and items' do
        let(:params) do
          {
            email: 'order@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }]
          }
        end

        it 'updates both' do
          expect(subject).to be_success
          order.reload
          expect(order.email).to eq('order@example.com')
          expect(order.line_items.find_by(variant: variant)).to be_present
        end
      end

      context 'with item that fails (currency mismatch)' do
        let(:order) { create(:order, customer: user, store: store, currency: 'GBP') }
        let(:params) do
          {
            email: 'gbp@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }]
          }
        end

        it 'rolls back the entire update' do
          expect(subject).to be_failure
          expect(order.reload.email).not_to eq('gbp@example.com')
          expect(order.line_items.count).to eq(0)
        end

        it 'rolls back the entire update when the caller holds the order lock' do
          result = nil
          order.with_lock { result = described_class.call(order: order, params: params) }

          expect(result).to be_failure
          expect(order.reload.email).not_to eq('gbp@example.com')
        end
      end

      context 'with invalid variant in items' do
        let(:params) do
          {
            email: 'before@example.com',
            items: [{ variant_id: 'variant_doesnotexist', quantity: 1 }]
          }
        end

        it 'raises RecordNotFound and does not commit attribute changes' do
          expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
          expect(order.reload.email).not_to eq('before@example.com')
        end
      end

      context 'with empty items array' do
        let(:params) { { items: [] } }

        it 'is a no-op for items, returns success' do
          expect(subject).to be_success
          expect(order.line_items.count).to eq(0)
        end
      end

      context 'replaces an existing line item quantity' do
        let!(:existing) { create(:line_item, order: order, variant: variant, quantity: 5) }
        let(:params) do
          { items: [{ variant_id: variant.prefixed_id, quantity: 2 }] }
        end

        it 'sets quantity to 2 (not 7)' do
          expect(subject).to be_success
          expect(existing.reload.quantity).to eq(2)
        end
      end

      context 'with string keys' do
        let(:params) do
          { 'email' => 'string@example.com', 'items' => [{ 'variant_id' => variant.prefixed_id, 'quantity' => 1 }] }
        end

        it 'handles string keys' do
          expect(subject).to be_success
          order.reload
          expect(order.email).to eq('string@example.com')
          expect(order.line_items.find_by(variant: variant)).to be_present
        end
      end

      describe 'shipment rebuild' do
        # Order seeded with a shipping address + line item + an initial shipment.
        let(:initial_address) { create(:address, country: country, state: state) }
        let(:order) do
          o = create(:order, customer: user, store: store, ship_address: initial_address)
          described_class.call(order: o, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
          o.reload
        end

        it 'starts with shipments built from the seeded data' do
          expect(order.shipments).not_to be_empty
          expect(order.delivery_total).to eq(5)
        end

        context 'when the draft moves to a market that sells its lines for less' do
          let(:outlet_market) { create(:market, name: 'Outlet', currency: order.currency, store: store) }
          let(:price_list) { create(:price_list, :active, store: store) }
          let(:params) { { market_id: outlet_market.prefixed_id } }

          before do
            shipping_method.calculator = Spree::Calculator::Shipping::FlatPercentItemTotal.new(preferred_flat_percent: 10)
            shipping_method.save!
            create(:market_price_rule, price_list: price_list, market_ids: [outlet_market.id])
            create(:price, variant: variant, currency: order.currency, amount: 5, price_list: price_list)
            described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
          end

          it 'quotes delivery again on the new prices' do
            expect(subject).to be_success

            order.reload
            expect(order.item_total).to eq(5)
            expect(order.delivery_total).to eq(0.5)
          end
        end

        context 'when items change' do
          let(:params) { { items: [{ variant_id: variant.prefixed_id, quantity: 3 }] } }

          it 'rebuilds shipments to reflect the new line item state' do
            old_shipment_ids = order.shipments.map(&:id)

            expect(subject).to be_success

            order.reload
            new_shipment_ids = order.shipments.map(&:id)

            expect(order.line_items.find_by(variant: variant).quantity).to eq(3)
            expect(new_shipment_ids).not_to be_empty
            expect(new_shipment_ids & old_shipment_ids).to be_empty
            expect(order.fulfillments.first.inventory_units.sum(:quantity)).to eq(3)
            expect(order.delivery_total).to eq(5)
          end
        end

        context 'when shipping address changes' do
          let(:new_address_attrs) do
            {
              firstname: 'Bob', lastname: 'Stone',
              address1: '99 New Street', city: 'Other City',
              zipcode: Spree::TestingSupport::CountryPool.postal_code_for(other_country.iso),
              phone: '555-000-9999',
              country_code: other_country.iso, state_abbr: other_state.abbr
            }
          end
          let(:params) { { shipping_address: new_address_attrs } }

          it 'rebuilds shipments against the new address' do
            old_shipment_ids = order.shipments.map(&:id)

            expect(subject).to be_success

            order.reload
            expect(order.ship_address.country_code).to eq(other_country.iso)
            expect(order.ship_address.address1).to eq('99 New Street')

            new_shipment_ids = order.shipments.map(&:id)
            expect(new_shipment_ids).not_to be_empty
            expect(new_shipment_ids & old_shipment_ids).to be_empty
          end
        end

        context 'when an admin chose a rate' do
          let(:initial_address) { create(:address, customer: user, country: country, state: state) }
          let!(:express) do
            create(:delivery_method, name: 'Express').tap do |method|
              method.calculator.preferred_amount = 15
              method.calculator.save
            end
          end

          before do
            fulfillment = order.fulfillments.first
            fulfillment.selected_delivery_rate_id = fulfillment.delivery_rates.find_by!(delivery_method: express).id
          end

          context 'and items change' do
            let(:params) { { items: [{ variant_id: variant.prefixed_id, quantity: 3 }] } }

            it 'keeps the chosen rate at its price' do
              expect(subject).to be_success

              expect(order.reload.fulfillments.first.selected_delivery_rate.delivery_method).to eq(express)
              expect(order.delivery_total).to eq(15)
            end
          end

          # An address edited in place keeps its id, yet it is a new destination.
          context 'and the shipping address is edited in place' do
            let(:params) { { shipping_address: { id: initial_address.id, address1: '5 Edited Way' } } }

            it 'rebuilds from the default rate' do
              expect(subject).to be_success

              order.reload
              expect(order.ship_address_id).to eq(initial_address.id)
              expect(order.ship_address.address1).to eq('5 Edited Way')
              expect(order.fulfillments.first.selected_delivery_rate.delivery_method).to eq(shipping_method)
              expect(order.delivery_total).to eq(5)
            end
          end

          context 'and the shipping address is edited in place while the customer changes' do
            let(:params) do
              { customer_id: create(:user).id, shipping_address: { id: initial_address.id, address1: '5 Edited Way' } }
            end

            # Releasing the first customer's credit reloads the order mid-update.
            let!(:store_credit) { create(:store_credit, customer: user, store: store, amount: 3, currency: order.currency) }

            before do
              create(:store_credit_payment_method, store: store)
              expect(Spree::StoreCredits::Apply.call(order: order)).to be_success
              expect(order.payments.store_credits.valid.sum(:amount)).to eq(3)
            end

            it 'still rebuilds from the default rate' do
              expect(subject).to be_success

              order.reload
              expect(order.payments.store_credits.valid).to be_empty
              expect(store_credit.reload.amount_remaining).to eq(3)
              expect(order.ship_address.address1).to eq('5 Edited Way')
              expect(order.fulfillments.first.selected_delivery_rate.delivery_method).to eq(shipping_method)
              expect(order.delivery_total).to eq(5)
            end
          end

          context 'and only the recipient phone is edited' do
            let(:params) { { shipping_address: { id: initial_address.id, phone: '555-0000' } } }

            it 'keeps the chosen rate' do
              expect(subject).to be_success

              order.reload
              expect(order.ship_address.phone).to eq('555-0000')
              expect(order.fulfillments.first.selected_delivery_rate.delivery_method).to eq(express)
              expect(order.delivery_total).to eq(15)
            end
          end
        end

        # The admin controller sends the public names; the column names and the
        # Rails nested-attributes key stay accepted for existing callers.
        %i[shipping_address ship_address ship_address_attributes].each do |key|
          context "when the shipping address arrives as #{key}" do
            let(:params) { { key => attributes_for(:address).merge(address1: '1 Accepted Way') } }

            it 'applies the address' do
              expect(subject).to be_success
              expect(order.reload.ship_address.address1).to eq('1 Accepted Way')
            end
          end
        end

        # Every spelling is removed from the payload, so a client sending more
        # than one never leaves a key behind: a stray hash would reach the
        # belongs_to writer, and a stray `_attributes` key would quietly
        # overwrite the address applied here.
        context 'when the payload carries several spellings' do
          let(:params) do
            {
              shipping_address: attributes_for(:address).merge(address1: '1 Public Way'),
              ship_address: attributes_for(:address).merge(address1: '2 Column Way'),
              ship_address_attributes: attributes_for(:address).merge(address1: '3 Nested Way')
            }
          end

          it 'applies the public name and ignores the rest' do
            expect(subject).to be_success
            expect(order.reload.ship_address.address1).to eq('1 Public Way')
          end
        end

        context 'when only the column and nested spellings are sent' do
          let(:params) do
            {
              ship_address: attributes_for(:address).merge(address1: '2 Column Way'),
              ship_address_attributes: attributes_for(:address).merge(address1: '3 Nested Way')
            }
          end

          it 'prefers the column name' do
            expect(subject).to be_success
            expect(order.reload.ship_address.address1).to eq('2 Column Way')
          end
        end

        # The address rows are written before the order itself is saved, so a
        # failure afterwards has to take them with it.
        context 'when a scalar attribute is invalid alongside a valid address' do
          let(:params) do
            {
              shipping_address: attributes_for(:address).merge(address1: '9 Rolled Back Rd'),
              payment_status: 'not-a-real-status'
            }
          end

          it 'fails and leaves no address behind' do
            expect(subject).to be_failure
            expect(order.reload.ship_address.address1).not_to eq('9 Rolled Back Rd')
            expect(Spree::Address.where(address1: '9 Rolled Back Rd')).to be_empty
          end
        end

        # A rejected batch carries its reason on the Result, not on the order,
        # so raising RecordInvalid on the untouched order used to render a 422
        # with an empty message — the dashboard had nothing to display.
        context 'when the items batch is rejected' do
          let(:params) do
            { items: [{ variant_id: variant.prefixed_id, quantity: 1, price: '12,50' }] }
          end

          it 'fails with the reason on the order' do
            expect(subject).to be_failure
            expect(order.errors.full_messages.join).to include('non-negative number')
            expect(subject.error.to_s).to include('non-negative number')
          end
        end

        context 'when neither items nor shipping address change' do
          let(:params) { { customer_note: 'whatever' } }

          it 'does not rebuild shipments — same shipment IDs stay in place' do
            old_shipment_ids = order.shipments.map(&:id)

            expect(subject).to be_success

            order.reload
            expect(order.shipments.map(&:id)).to match_array(old_shipment_ids)
            expect(order.customer_note).to eq('whatever')
          end
        end

        # A placed order's fulfillments carry the stock it promised, so an
        # edit adjusts them in place instead of replacing them.
        context 'when the order is placed and items change' do
          let(:params) { { items: [{ variant_id: variant.prefixed_id, quantity: 3 }] } }

          before { order.update_columns(status: 'placed', completed_at: Time.current) }

          it 'keeps the fulfillments and puts the new units on them' do
            old_shipment_ids = order.shipments.map(&:id)

            expect(subject).to be_success

            order.reload
            expect(order.shipments.map(&:id)).to match_array(old_shipment_ids)
            expect(order.fulfillments.first.fulfillment_items.sum(:quantity)).to eq(3)
          end

          it 'measures what has been paid against the new total' do
            create(:payment, amount: order.total, order: order, status: 'completed')
            order.update_statuses!

            expect { subject }.to change { order.reload.payment_status }.from('paid').to('partially_paid')
          end

          it 'records the edit as a confirmed order change' do
            line_item = order.line_items.find_by!(variant: variant)

            expect(subject).to be_success

            change = order.order_changes.sole
            expect(change.status).to eq('confirmed')
            expect(change.actions.map { |action| [action.kind, action.line_item_id, action.quantity] }).
              to eq([['update_item', line_item.id, 3]])
          end

          it 'is refused while another change to the order is open' do
            create(:order_change, order: order, status: 'requested')

            expect(subject).to be_failure
            expect(order.errors.full_messages).to eq([I18n.t('spree.order_change_in_progress')])
            expect(order.reload.line_items.find_by!(variant: variant).quantity).not_to eq(3)
          end

          context 'with a variant the order does not carry' do
            let(:other_variant) { create(:product_in_stock).default_variant }
            let(:params) { { items: [{ variant_id: other_variant.prefixed_id, quantity: 1, metadata: { gift: 'yes' } }] } }

            it 'adds it through the change and keeps its metadata' do
              expect(subject).to be_success

              expect(order.order_changes.sole.actions.map(&:kind)).to eq(['add_item'])
              expect(order.reload.line_items.find_by!(variant: other_variant).metadata).to eq('gift' => 'yes')
            end
          end

          context 'with quantity zero' do
            let(:params) { { items: [{ variant_id: variant.prefixed_id, quantity: 0 }] } }

            it 'removes the line through the change' do
              expect(subject).to be_success

              expect(order.order_changes.sole.actions.map(&:kind)).to eq(['remove_item'])
              expect(order.reload.line_items.where(variant: variant)).to be_empty
            end
          end
        end
      end

      describe 'final totals refresh' do
        it 'persists totals after the pipeline runs' do
          described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 2 }] })

          order.reload
          expect(order.line_items.first.quantity).to eq(2)
          expect(order.item_total).to eq(variant.amount_in(order.currency) * 2)
          expect(order.total).to eq(order.item_total + order.delivery_total + order.adjustment_total)
        end
      end

      describe 'with an automatic free-shipping promotion' do
        let!(:promotion) { create(:free_shipping_promotion, kind: :automatic) }
        let(:initial_address) { create(:address, country: country, state: state) }
        let(:order) { create(:order, customer: user, store: store, ship_address: initial_address) }

        it 'applies the promo when items are added so delivery cost nets to zero' do
          described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })

          order.reload
          shipment = order.fulfillments.first
          expect(shipment).to be_present
          expect(shipment.adjustment_total).to eq(-5)
          expect(order.fulfillment_discount).to eq(5)
          expect(order.total).to eq(order.item_total)
        end

        it 're-applies the promo when shipping address changes' do
          # Seed: order with line item + shipments + promo applied
          described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
          order.reload
          expect(order.fulfillment_discount).to eq(5)

          # Move to a different country — shipments rebuild, promo must re-apply
          described_class.call(order: order, params: {
            shipping_address: {
              firstname: 'Bob', lastname: 'Stone',
              address1: '99 New Street', city: 'Other City',
              zipcode: Spree::TestingSupport::CountryPool.postal_code_for(other_country.iso),
              phone: '555-000-9999',
              country_code: other_country.iso, state_abbr: other_state.abbr
            }
          })

          order.reload
          expect(order.fulfillments.first.adjustment_total).to eq(-5)
          expect(order.fulfillment_discount).to eq(5)
          expect(order.total).to eq(order.item_total)
        end
      end
    end
  end
end
