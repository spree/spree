require 'spec_helper'

module Spree
  RSpec.describe Orders::Update do
    use_record_fixtures

    let(:store) { @default_store }
    let(:user) { spree_customers(:jane) }
    let(:product) { spree_products(:lamp) }
    let(:variant) { product.default_variant }

    # Real shipping setup so Stock::Coordinator can produce shipments
    # for the rebuild flows.
    let(:country) { @default_country }
    let(:state)   { country.states.first }
    let(:other_country) { Spree::Country.by_iso('FR') }
    let(:other_state)   { other_country.states.first }
    let!(:zone) { Spree::Zone.create!(name: 'Zone 1') }
    let!(:other_zone) { Spree::Zone.create!(name: 'Zone 2') }
    let!(:shipping_method) do
      spree_delivery_methods(:ups).tap do |sm|
        sm.calculator.preferred_amount = 5
        sm.calculator.save
      end
    end
    let!(:stock_location) { spree_stock_locations(:shop) }

    let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user) } }

    describe '#call' do
      subject { described_class.call(order: order, params: params) }

      context 'with a channel from another store' do
        let(:params) do
          { channel_id: Spree::Channel.create!(
            name: 'Channel 1',
            code: 'channel-1',
            store: spree_stores(:other)
          ).prefixed_id }
        end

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

      context "changing the order's language" do
        let!(:eur_market) do
          create_market(
            countries: [Spree::Country.by_iso('DE')],
            name: 'Europe',
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: store,
            supported_locales: 'en,de'
          )
        end
        let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user, market: eur_market, currency: 'EUR', locale: 'en') } }

        # The store memoizes the languages its markets offer; read it afresh.
        before { order.reload }

        context 'changing the language to one the market offers' do
          let(:params) { { locale: 'de' } }

          it 'changes it' do
            expect(subject).to be_success
            expect(order.reload.locale).to eq('de')
          end
        end

        context 'sending a blank language' do
          let(:params) { { locale: '' } }

          it "keeps the order's language rather than taking the request's" do
            Spree::Current.set(locale: 'de') { expect(subject).to be_success }
            expect(order.reload.locale).to eq('en')
          end
        end

        context 'changing the language to one the market does not offer' do
          let(:params) { { locale: 'fr' } }

          it 'refuses the change' do
            expect(subject).to be_failure
            expect(order.errors[:locale]).to include(I18n.t('spree.locale_not_supported_by_market'))
            expect(order.reload.locale).to eq('en')
          end
        end
      end

      context 'moving a draft to another customer' do
        let(:other_customer) { spree_customers(:sam) }
        let(:order) do
          spree_orders(:unpacked).tap do |order|
            order.update!(customer: user)
            order.line_items.first.update!(price: 90)
          end
        end
        let(:params) { { customer_id: other_customer.id } }

        before { order.update_column(:total, 90) }

        context "with the first customer's store credit applied" do
          let!(:store_credit) do
            create_store_credit(customer: user, store: store, amount: 15, currency: order.currency)
          end

          before do
            Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true, store: store)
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
          let(:gift_card) { Spree::GiftCard.create!(customer: user, store: store, amount: 25, currency: order.currency) }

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
          let(:gift_card) { Spree::GiftCard.create!(store: store, amount: 25, currency: order.currency) }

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
        let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user, currency: 'GBP') } }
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
        let!(:existing) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 5) }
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
        let(:initial_address) do
          create_address(address1: '1 Lovely Street', country_code: country.iso, state_code: state.abbr)
        end
        let(:order) do
          o = spree_orders(:empty).tap { |order| order.update!(customer: user, ship_address: initial_address) }
          described_class.call(order: o, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
          o.reload
        end

        it 'starts with shipments built from the seeded data' do
          expect(order.shipments).not_to be_empty
          expect(order.delivery_total).to eq(5)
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
          let(:initial_address) do
            create_address(address1: '2 Lovely Street', owner: user, country_code: country.iso, state_code: state.abbr)
          end
          let!(:express) do
            create_delivery_method(name: 'Express').tap do |method|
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
              { customer_id: spree_customers(:sam).id, shipping_address: { id: initial_address.id, address1: '5 Edited Way' } }
            end

            # Releasing the first customer's credit reloads the order mid-update.
            let!(:store_credit) do
              create_store_credit(customer: user, store: store, amount: 3, currency: order.currency)
            end

            before do
              Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 2', auto_capture: true, store: store)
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

        let(:address_attrs) do
          {
            first_name: 'John', last_name: 'Doe', company: 'Company',
            address1: '1 Lovely Street', city: 'New York', postal_code: '10118',
            country_code: 'US', state_code: 'NY', phone: '555-555-0199'
          }
        end

        # The admin controller sends the public names; the column names and the
        # Rails nested-attributes key stay accepted for existing callers.
        %i[shipping_address ship_address ship_address_attributes].each do |key|
          context "when the shipping address arrives as #{key}" do
            let(:params) { { key => address_attrs.merge(address1: '1 Accepted Way') } }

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
              shipping_address: address_attrs.merge(address1: '1 Public Way'),
              ship_address: address_attrs.merge(address1: '2 Column Way'),
              ship_address_attributes: address_attrs.merge(address1: '3 Nested Way')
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
              ship_address: address_attrs.merge(address1: '2 Column Way'),
              ship_address_attributes: address_attrs.merge(address1: '3 Nested Way')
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
              shipping_address: address_attrs.merge(address1: '9 Rolled Back Rd'),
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
            create_payment(response_code: 'BGS-1', amount: order.total, order: order, status: 'completed')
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
            Spree::OrderChange.create!(order: order, status: 'requested')

            expect(subject).to be_failure
            expect(order.errors.full_messages).to eq([I18n.t('spree.order_change_in_progress')])
            expect(order.reload.line_items.find_by!(variant: variant).quantity).not_to eq(3)
          end

          context 'with a variant the order does not carry' do
            let(:other_variant) { spree_products(:chair).default_variant }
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

      describe 'with an automatic whole-order promotion for a customer group' do
        let(:customer_group) { create(:customer_group, store: store) }
        let(:member) { create(:user) }
        let!(:promotion) do
          create(:promotion, code: nil, kind: :automatic, store: store).tap do |promotion|
            Spree::Promotion::Rules::CustomerGroup.create!(promotion: promotion, preferred_customer_group_ids: [customer_group.id])
            calculator = Spree::Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10)
            Spree::Promotion::Actions::CreateAdjustment.create!(calculator: calculator, promotion: promotion)
          end
        end

        before { create(:customer_group_user, customer_group: customer_group, customer: member) }

        it 'applies it when items are added to an order for a customer in the group' do
          member_order = create(:order, customer: member, store: store)

          described_class.call(order: member_order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })

          member_order.reload
          expect(member_order.promotions).to include(promotion)
          expect(member_order.discount_total).to eq(-(member_order.item_total * 10 / 100).round(2))
        end

        it 'applies it when the order moves to a customer in the group, and drops the discount when it moves back' do
          described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
          expect(order.reload.discount_total).to eq(0)

          described_class.call(order: order, params: { customer_id: member.id })
          expect(order.reload.promotions).to include(promotion)
          expect(order.discount_total).to eq(-(order.item_total * 10 / 100).round(2))

          described_class.call(order: order, params: { customer_id: user.id })
          expect(order.reload.discount_total).to eq(0)
        end
      end

      describe 'with an automatic promotion whose rule reads an attribute no core rule does' do
        # Named, so the rule row's STI type resolves.
        let(:metadata_rule_class) do
          stub_const('VipMetadataRule', Class.new(Spree::PromotionRule) do
            def applicable?(promotable)
              promotable.is_a?(Spree::Order)
            end

            def eligible?(order, _options = {})
              order.metadata.to_h['vip'] == '1'
            end
          end)
        end
        let!(:promotion) do
          create(:promotion, code: nil, kind: :automatic, store: store).tap do |promotion|
            metadata_rule_class.create!(promotion: promotion)
            calculator = Spree::Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10)
            Spree::Promotion::Actions::CreateAdjustment.create!(calculator: calculator, promotion: promotion)
          end
        end

        it 're-evaluates the promotion when that attribute changes' do
          described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
          expect(order.reload.discount_total).to eq(0)

          described_class.call(order: order, params: { metadata: { vip: '1' } })
          expect(order.reload.promotions).to include(promotion)
          expect(order.discount_total).to eq(-(order.item_total * 10 / 100).round(2))

          described_class.call(order: order, params: { metadata: { vip: '0' } })
          expect(order.reload.discount_total).to eq(0)
        end
      end

      describe 'with an automatic promotion that gifts a physical item' do
        let(:gift) { create(:product_in_stock).default_variant }
        let(:initial_address) { create(:address, country: country, state: state) }
        let(:order) { create(:order, customer: user, store: store, ship_address: initial_address) }
        let!(:promotion) do
          create(:promotion, code: nil, kind: :automatic, store: store).tap do |promotion|
            create(:promotion_action_create_line_items, promotion: promotion).
              promotion_action_line_items.create!(variant: gift, quantity: 1)
          end
        end

        it 'puts the gifted line on a fulfillment' do
          described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })

          order.reload
          gift_line = order.line_items.find_by(variant_id: gift.id)
          expect(gift_line).to be_present
          expect(order.fulfillments.flat_map(&:inventory_units).map(&:line_item_id)).to include(gift_line.id)
        end

        context 'when only the customer changes and that makes the order qualify' do
          let(:customer_group) { create(:customer_group, store: store) }
          let(:member) { create(:user) }

          before do
            Spree::Promotion::Rules::CustomerGroup.create!(promotion: promotion, preferred_customer_group_ids: [customer_group.id])
            create(:customer_group_user, customer_group: customer_group, customer: member)
          end

          it 'puts the gifted line on a fulfillment, though the edit builds none of its own' do
            described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
            expect(order.reload.line_items.find_by(variant_id: gift.id)).to be_nil

            described_class.call(order: order, params: { customer_id: member.id })

            order.reload
            gift_line = order.line_items.find_by(variant_id: gift.id)
            expect(gift_line).to be_present
            expect(order.fulfillments.flat_map(&:inventory_units).map(&:line_item_id)).to include(gift_line.id)
          end

          context 'and the order held only digital items until then' do
            let(:digital_variant) { create(:digital_product).default_variant }

            it 'builds a fulfillment for the gift and charges its delivery' do
              described_class.call(order: order, params: { items: [{ variant_id: digital_variant.prefixed_id, quantity: 1 }] })
              # A digital line sits on a fulfillment of its own, so the gift's
              # recalculation has one to rebuild.
              expect(order.reload.delivery_step_required?).to be(false)
              expect(order.fulfillments.flat_map(&:inventory_units).map(&:variant_id)).to eq([digital_variant.id])

              described_class.call(order: order, params: { customer_id: member.id })

              order.reload
              gift_line = order.line_items.find_by(variant_id: gift.id)
              expect(gift_line).to be_present
              expect(order.fulfillments.flat_map(&:inventory_units).map(&:line_item_id)).to include(gift_line.id)
              expect(order.delivery_total).to eq(5)
            end
          end

          it 'takes the gift off the fulfillments when the order stops qualifying' do
            described_class.call(order: order, params: { items: [{ variant_id: variant.prefixed_id, quantity: 1 }] })
            described_class.call(order: order, params: { customer_id: member.id })
            expect(order.reload.line_items.find_by(variant_id: gift.id)).to be_present

            described_class.call(order: order, params: { customer_id: user.id })

            order.reload
            expect(order.line_items.find_by(variant_id: gift.id)).to be_nil
            expect(order.fulfillments.flat_map(&:inventory_units).map(&:variant_id)).to contain_exactly(variant.id)
          end
        end
      end

      describe 'with an automatic free-shipping promotion' do
        let!(:promotion) do
          Spree::Promotion.create!(name: 'Free shipping', kind: :automatic, starts_at: 1.hour.ago, store: store).
            tap { |promotion| Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion) }
        end
        let(:initial_address) do
          create_address(address1: '3 Lovely Street', country_code: country.iso, state_code: state.abbr)
        end
        let(:order) { spree_orders(:empty).tap { |order| order.update!(customer: user, ship_address: initial_address) } }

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
