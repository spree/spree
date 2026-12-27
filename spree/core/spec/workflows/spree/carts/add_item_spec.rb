require 'spec_helper'

module Spree
  describe Carts::AddItem do
    use_record_fixtures

    subject { described_class }

    let(:cart) { spree_carts(:empty) }
    let(:variant) { spree_variants(:large_mug).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }
    let(:qty) { 1 }
    let(:execute) { subject.call(cart: cart, variant: variant, quantity: qty) }
    let(:value) { execute.value }
    let(:expected_line_item) { cart.reload.line_items.first }

    context 'add line item to cart' do
      it 'changes by one and recalculates totals' do
        expect { execute }.to change { cart.line_items.count }.by(1)
        expect(execute).to be_success
        expect(value).to eq expected_line_item
        expect(cart.reload.item_total).to eq 20
      end

      it 'estimates the whole cart once, not the new line' do
        Spree::TaxRate.create!(name: 'US', amount: 0.1, tax_category: variant.tax_category, country_code: 'US')
        estimates = []
        allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate).and_wrap_original do |original, owner, items = nil, **inputs|
          estimates << items
          original.call(owner, items, **inputs)
        end

        expect(execute).to be_success
        # A nil item list is a full estimate. A line quote passes that line.
        expect(estimates).to eq([nil])
        expect(cart.reload.line_items.first.additional_tax_total).to be_positive
      end
    end

    context 'when completion has claimed the cart' do
      # In checkout (it has an email), so an unfenced add would reach Reserve.
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(email: 'buyer@example.com') } }
      let!(:line_item) { cart.line_items.first }

      shared_examples 'refusing the direct mutation' do
        it 'rejects with completion_in_progress before reserving stock' do
          expect { execute }.not_to change(Spree::StockReservation, :count)

          expect(execute).to be_failure
          expect(execute.error.value[:code]).to eq('completion_in_progress')
          expect(execute.error.value[:message]).to eq(I18n.t('spree.cart_completion_in_progress'))
        end

        it 'leaves the claimed purchase unchanged' do
          expect { execute }.not_to(change { [cart.reload.line_items.pluck(:id, :quantity), cart.total] })
        end
      end

      context 'while the claim is live' do
        before { cart.update_column(:completing_at, Time.current) }

        include_examples 'refusing the direct mutation'
      end

      context 'after the claim expires behind a payment-covered retained draft' do
        let!(:draft) { Spree::Order.create!(email: 'buyer@example.com', store: cart.store, cart: cart) }

        before do
          cart.update_column(:completing_at, 6.minutes.ago)
          draft.update_column(:total, 10)
          create_payment(response_code: 'BGS-1', order: draft, amount: 10, status: 'pending')
        end

        include_examples 'refusing the direct mutation'

        it 'keeps the retained draft and its payment untouched' do
          expect { execute }.not_to(change { [draft.reload.payments.pluck(:id, :amount, :status), draft.line_items.count] })
        end
      end

      context 'after the claim expires with nothing retained' do
        before { cart.update_column(:completing_at, 6.minutes.ago) }

        it 'adds the item' do
          expect { execute }.to change { cart.reload.line_items.count }.by(1)
          expect(execute).to be_success
        end
      end

      context 'when completion claims the cart after the first check' do
        let(:stale_cart) { Spree::Cart.find(cart.id) }
        let(:execute) { subject.call(cart: stale_cart, variant: variant, quantity: qty) }

        before do
          stale_cart
          # Stands in for Complete claiming the row while the external
          # pricing and availability steps were running.
          allow_any_instance_of(described_class).to receive(:resolve_price).and_wrap_original do |original, *args|
            Spree::Cart.where(id: cart.id).update_all(completing_at: Time.current)
            original.call(*args)
          end
        end

        it 'refuses under the row lock without adding the item' do
          expect { execute }.not_to(change { cart.reload.line_items.count })
          expect(execute.error.value[:code]).to eq('completion_in_progress')
        end
      end

      context 'when completion finishes the cart while pricing runs' do
        let(:stale_cart) { Spree::Cart.find(cart.id) }
        let(:execute) { subject.call(cart: stale_cart, variant: variant, quantity: qty) }

        before do
          stale_cart
          # Finalize stamps completed_at and clears the claim in one write.
          allow_any_instance_of(described_class).to receive(:resolve_price).and_wrap_original do |original, *args|
            Spree::Cart.where(id: cart.id).update_all(completed_at: Time.current, completing_at: nil)
            original.call(*args)
          end
        end

        it 'refuses the completed cart and leaves its lines and total unchanged' do
          expect { execute }.not_to(change { [Spree::LineItem.where(cart_id: cart.id).pluck(:id, :quantity), Spree::Cart.find(cart.id).total] })
          expect(execute.error.value[:code]).to eq('completion_in_progress')
        end
      end

      context 'when the caller holds a cart loaded before the claim' do
        let(:stale_cart) { Spree::Cart.find(cart.id) }
        let(:execute) { subject.call(cart: stale_cart, variant: variant, quantity: qty) }

        before do
          stale_cart
          cart.update_column(:completing_at, Time.current)
        end

        it 'refuses before the availability check can answer instead' do
          expect_any_instance_of(described_class).not_to receive(:check_availability)

          expect(execute).to be_failure
          expect(execute.error.value[:code]).to eq('completion_in_progress')
        end
      end
    end

    context 'with same line item' do
      let!(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant) }

      it 'increments the existing line item instead of adding a new one' do
        expect(execute).to be_success
        expect(value).to eq expected_line_item
        expect(cart.line_items.count).to eq 1
        expect(expected_line_item.quantity).to eq(line_item.quantity + 1)
      end
    end

    context 'with fields customers fill in' do
      let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: cart.store) }
      let(:variant) do
        create_variant(
          sku: 'SKU-1',
          prices: [{ currency: 'USD', amount: 20 }],
          product: create_product(sku: 'PRODUCT-1', store: cart.store, product_type: product_type, name: 'Signet ring')
        )
      end
      let!(:engraving) do
        create_custom_field_definition(
          resource_type: 'Spree::LineItem',
          key: 'engraving',
          label: 'Engraving',
          storefront_writable: true,
          store: cart.store
        )
      end

      before { product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving) }

      def add(value, quantity: 1)
        subject.call(cart: cart.reload, variant: variant, quantity: quantity, custom_fields: [{ key: 'custom.engraving', value: value }])
      end

      it 'keeps lines with different values apart and joins a line with the same values' do
        expect(add('Anna')).to be_success
        expect(add('Ben')).to be_success
        expect(add('Anna')).to be_success

        lines = cart.reload.line_items.map { |line| [line.get_custom_field('custom.engraving').value, line.quantity] }
        expect(lines).to contain_exactly(['Anna', 2], ['Ben', 1])
      end

      it 'adds a line of its own for an item without values' do
        add('Anna')

        expect(execute).to be_success
        expect(cart.reload.line_items.count).to eq(2)
      end

      it 'refuses a field the product does not take, even onto a matching line' do
        execute
        other = create_custom_field_definition(
          resource_type: 'Spree::LineItem',
          storefront_writable: true,
          store: cart.store,
          key: 'gift_note',
          label: 'Gift note'
        )

        result = subject.call(cart: cart.reload, variant: variant, custom_fields: [{ key: other.full_key, value: 'Hi' }])

        expect(result).to be_failure
        expect(result.error.value.details[:'custom_fields.custom.gift_note']).to include(a_hash_including(error: :not_taken_by_product))
        expect(cart.reload.line_items.sum(:quantity)).to eq(1)
      end
    end

    context 'with a gift card recipient' do
      let(:variant) { spree_products(:shirt).tap { |product| product.update!(gift_card: true) }.default_variant }
      let(:recipient) { { email: 'friend@example.com', name: 'Alex', message: 'Enjoy' } }
      let(:execute) { subject.call(cart: cart, variant: variant, quantity: qty, recipient: recipient) }

      it 'records who the line is for' do
        expect(execute).to be_success
        expect(value.gift_card_recipient).to have_attributes(email: 'friend@example.com', name: 'Alex', message: 'Enjoy')
      end

      it 'joins the line already going to the same person' do
        subject.call(cart: cart, variant: variant, recipient: recipient)

        expect(execute).to be_success
        expect(cart.line_items.count).to eq(1)
        expect(value.quantity).to eq(2)
      end

      it 'starts a new line for someone else' do
        subject.call(cart: cart, variant: variant, recipient: recipient.merge(email: 'other@example.com'))

        expect(execute).to be_success
        expect(cart.line_items.count).to eq(2)
        expect(cart.line_items.map { |line_item| line_item.gift_card_recipient.email }).to contain_exactly('friend@example.com', 'other@example.com')
      end

      it 'keeps a line without a recipient apart' do
        subject.call(cart: cart, variant: variant)

        expect(execute).to be_success
        expect(cart.line_items.count).to eq(2)
      end

      it 'refuses an invalid email without adding the line' do
        result = subject.call(cart: cart, variant: variant, recipient: { email: 'not-an-email' })

        expect(result).to be_failure
        expect(cart.line_items.count).to eq(0)
      end

      context 'when the variant is not a gift card' do
        let(:variant) { spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }

        it 'refuses' do
          expect(execute).to be_failure
          expect(execute.error.to_s).to include('A recipient can only be given for a gift card.')
          expect(cart.line_items.count).to eq(0)
        end
      end
    end

    context 'not given a fulfillment' do
      it 'ensures updated fulfillments' do
        expect(cart).to receive(:ensure_updated_fulfillments)
        expect(execute).to be_success
      end
    end

    context 'with store_credits payment' do
      let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: spree_customers(:jane)) } }
      let!(:payment) do
        create_payment(
          cart: cart,
          payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true),
          source: create_store_credit(customer: cart.customer, amount: 150),
          amount: 5
        )
      end

      it 'invalidates the store credit payment' do
        expect { execute }.to change { cart.payments.store_credits.count }.by(-1)
      end
    end

    context 'with a gift card paying part of the total' do
      let(:gift_card) { Spree::GiftCard.create!(amount: 30, store: cart.store) }

      before do
        Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true)
        subject.call(cart: cart, variant: variant, quantity: 1)
        cart.apply_gift_card(gift_card)
      end

      it 'keeps the card on the cart and grows its payment up to its balance' do
        expect(cart.reload.gift_card_total).to eq(20)

        expect(execute).to be_success

        expect(cart.reload.gift_card).to eq(gift_card)
        expect(cart.total).to eq(40)
        expect(cart.gift_card_total).to eq(30)
        expect(cart.amount_due).to eq(10)
        expect(gift_card.reload.amount_used).to eq(30)
      end
    end

    # The card is released under a lock after the delivery rebuild has warned
    # about the dropped delivery, which is not saved anywhere.
    context 'with a gift card paying only delivery when the change leaves no delivery' do
      let(:cart) { spree_carts(:ready_for_delivery).tap { |cart| cart.line_items.sole.update_columns(price: 0) } }
      let(:variant) { cart.line_items.sole.variant }
      let(:gift_card) { Spree::GiftCard.create!(amount: 30, store: cart.store) }

      before do
        Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 2', auto_capture: true)
        Spree::Price.where(variant_id: variant.id).update_all(amount: 0)
        Spree.cart_recalculate_workflow.call(cart: cart)
        cart.apply_gift_card(gift_card)
        Spree::DeliveryMethod.update_all(deleted_at: Time.current)
      end

      it 'releases the card and keeps the delivery warning' do
        expect(cart.reload.gift_card_total).to eq(10)

        expect(execute).to be_success

        expect(cart.total).to eq(0)
        expect(cart.gift_card).to be_nil
        expect(cart.warnings.pluck(:code)).to include('delivery_unavailable')
        expect(gift_card.reload.amount_used).to eq(0)
      end
    end

    context 'running promotions' do
      let(:promotion) { Spree::Promotion.create!(name: 'Promo', code: 'CODE-1', starts_at: 1.hour.ago, kind: :automatic) }
      let(:calculator) { Spree::Calculator::FlatRate.new(preferred_amount: 10) }

      context 'one active order promotion' do
        let!(:action) { Spree::Promotion::Actions::CreateAdjustment.create(promotion: promotion, calculator: calculator) }

        before do
          subject.call(cart: cart, variant: variant, quantity: 1)
          cart.reload
        end

        it 'creates valid discount on the cart' do
          subject.call(cart: cart, variant: variant, quantity: 1)
          expect(cart.discounts.to_a.sum(&:amount)).not_to eq 0
          expect(cart.reload.total).to eq 30
        end
      end

      context 'one active line item promotion' do
        let!(:action) { Spree::Promotion::Actions::CreateItemAdjustments.create(promotion: promotion, calculator: calculator) }

        before do
          subject.call(cart: cart, variant: variant, quantity: 1)
          cart.reload
        end

        it 'creates valid line item discount on the cart' do
          subject.call(cart: cart, variant: variant, quantity: 1)
          expect(cart.discounts.for_line_items.to_a.sum(&:amount)).not_to eq 0
          expect(cart.reload.total).to eq 30
        end
      end

      context 'VAT for variant with percent promotion' do
        let!(:category) { Spree::TaxCategory.create name: 'Taxable Foo' }
        let!(:rate) do
          Spree::TaxRate.create(
            name: 'Tax Rate 1',
            amount: 0.25,
            tax_category: category,
            country_code: @default_country&.iso
          )
        end

        before { cart.market.update!(tax_inclusive: true) }
        let(:variant) do
          spree_products(:shirt).update!(tax_category: category, prices: [{ currency: 'USD', amount: 1000 }])
          spree_variants(:shirt)
        end
        let(:calculator) { Spree::Calculator::PercentOnLineItem.new(preferred_percent: 50) }
        let!(:action) { Spree::Promotion::Actions::CreateItemAdjustments.create(promotion: promotion, calculator: calculator) }

        it 'adds included tax for the discounted amount' do
          expect(cart.included_tax_total.to_f).to eq(0.00)
          subject.call(cart: cart, variant: variant, quantity: 1)
          expect(cart.reload.included_tax_total.to_f).to eq(100)
        end

        it 'adds included tax after two adds' do
          subject.call(cart: cart, variant: variant, quantity: 1)
          expect(cart.reload.included_tax_total.to_f).to eq(100)
          subject.call(cart: cart, variant: variant, quantity: 1)
          expect(cart.reload.included_tax_total.to_f).to eq(200)
        end
      end
    end

    # The variant and quantity are checked and priced before the line is
    # built; an `options` value replacing them would sell something else at
    # the checked item's price.
    context 'options naming another variant' do
      let(:expensive_variant) { spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 2000 }]) } }
      let(:options) { { variant_id: expensive_variant.id, id: 999 } }
      let(:execute) { subject.call(cart: cart, variant: variant, quantity: 1, options: options) }

      it 'keeps the checked variant and its price' do
        expect(execute).to be_success
        line_item = cart.line_items.first
        expect(line_item.variant).to eq(variant)
        expect(line_item.price).to eq(20)
      end
    end

    context 'pass invalid arguments' do
      context 'different quantity in argument and in options' do
        let(:options) { { quantity: 2 } }
        let(:execute) { subject.call(cart: cart, variant: variant, quantity: 3, options: options) }

        it 'takes the checked quantity, not the one in options' do
          expect(execute).to be_success
          line_item = cart.line_items.first
          expect(line_item.quantity).to eq 3
        end
      end

      context 'no quantity in argument nor in options' do
        let(:options) { {} }
        let(:execute) { subject.call(cart: cart, variant: variant, quantity: nil, options: options) }

        it 'sets the default' do
          expect(execute).to be_success
          line_item = cart.line_items.first
          expect(line_item.quantity).to eq 1
        end
      end

      context 'not permitted option' do
        let(:options) { { dummy_param: true } }
        let(:execute) { subject.call(cart: cart, variant: variant, quantity: 1, options: options) }

        it 'ignores the option' do
          expect(execute).to be_success
          line_item = cart.line_items.first
          expect(line_item.quantity).to eq 1
        end
      end

      context 'pass non-existing variant' do
        let(:other_variant) { spree_variants(:large_hoodie) }
        let(:execute) { subject.call(cart: cart, variant: other_variant, quantity: 1) }

        before { Spree::Variant.find(other_variant.id).destroy }

        it 'fails without adding a line item' do
          expect(execute).to be_failure
          cart.reload
          expect(cart.line_items.count).to eq 0
        end
      end

      context 'variant does not have the desired quantity' do
        let(:execute) { subject.call(cart: cart, variant: variant, quantity: 10) }

        before { variant.stock_levels.first.update backorderable: false }

        it 'fails without adding a line item' do
          expect(execute).to be_failure
          cart.reload
          expect(cart.line_items.count).to eq 0
        end
      end

      context 'variant has been discontinued' do
        let(:variant) { spree_variants(:large_hoodie).tap { |variant| variant.update!(discontinue_on: 1.day.ago) } }
        let(:execute) { subject.call(cart: cart, variant: variant, quantity: 10) }

        it 'fails without adding a line item' do
          expect(execute).to be_failure
          cart.reload
          expect(cart.line_items.count).to eq 0
        end
      end
    end

    context 'pre-order before the scheduled publish date' do
      let(:store) { @default_store }
      let(:channel) { store.default_channel }
      let(:variant) { spree_variants(:large_hoodie).tap { |variant| variant.update!(prices: [{ currency: 'USD', amount: 20 }]) } }

      before do
        # No stock; the backorder_limit is the cap (not backorderable).
        variant.stock_levels.first.update!(backorderable: false)
        variant.stock_levels.first.set_count_on_hand(0)
        variant.update!(preorderable: true, backorder_limit: 5)

        # Scheduled to publish later — embargoed unless preorderable.
        publication = variant.product.product_publications.find_or_create_by!(channel: channel)
        publication.update!(published_at: 2.months.from_now)
        variant.product.product_publications.reset
      end

      it 'adds the not-yet-published, preorderable item to the cart' do
        expect { execute }.to change { cart.line_items.count }.by(1)
        expect(execute).to be_success
      end

      it 'caps the pre-order at the backorder_limit' do
        result = subject.call(cart: cart, variant: variant, quantity: 6)
        expect(result).to be_failure
        expect(cart.reload.line_items).to be_empty
      end

      context 'with no backorder_limit (unlimited)' do
        before { variant.update!(backorder_limit: nil) }

        it 'accepts a pre-order beyond any stock count' do
          result = subject.call(cart: cart, variant: variant, quantity: 100)
          expect(result).to be_success
          expect(cart.reload.line_items.first.quantity).to eq 100
        end
      end

      context 'when the variant is not preorderable' do
        before do
          # Plenty of stock so the publish embargo is the only rejection cause.
          variant.update!(preorderable: false)
          variant.stock_levels.first.set_count_on_hand(10)
        end

        it 'is rejected because the product is not yet published' do
          expect(execute).to be_failure
          expect(cart.reload.line_items).to be_empty
        end
      end
    end

    context 'setting metadata' do
      context 'via metadata param' do
        let(:metadata) { { 'gift_message' => 'Happy Birthday!' } }
        let(:execute) { subject.call(cart: cart, variant: variant, quantity: qty, metadata: metadata) }

        it 'stores metadata on the line item' do
          expect(execute).to be_success
          cart.reload
          expect(cart.line_items.first.metadata).to eq metadata
        end
      end
    end

    context 'when variant has price in the cart currency, but with amount set to nil' do
      let(:call_workflow) { subject.call(cart: cart, variant: variant, quantity: 1) }

      before do
        allow(Spree::Config).to receive(:allow_empty_price_amount).and_return(true)
        variant.prices.first.update(amount: nil)
      end

      it 'does not add the item and returns failure' do
        expect(call_workflow).to be_failure
        expect(call_workflow.error).not_to be_nil
      end
    end

    context 'stock reservations' do
      before do
        variant.stock_levels.first.update!(backorderable: false)
        variant.stock_levels.first.set_count_on_hand(10)
      end

      context 'when the cart is mid-checkout' do
        let(:cart) { Spree::Cart.create!(currency: 'USD', email: 'buyer@example.com') }

        it 'creates a reservation for the new line item' do
          expect { execute }.to change { Spree::StockReservation.where(cart_id: cart.id).count }.by(1)
          expect(execute).to be_success
        end

        it 'fails when adding more than available and rolls back the line item' do
          variant.stock_levels.first.set_count_on_hand(0)

          result = subject.call(cart: cart, variant: variant, quantity: 1)

          expect(result).to be_failure
          expect(cart.reload.line_items).to be_empty
        end
      end

      context 'when the cart is not yet in checkout' do
        let(:cart) { Spree::Cart.create!(currency: 'USD') }

        it 'does not create a reservation' do
          expect { execute }.not_to change { Spree::StockReservation.count }
          expect(execute).to be_success
        end
      end

      context 'when stock_reservations_enabled is false' do
        let(:cart) { Spree::Cart.create!(currency: 'USD', email: 'buyer@example.com') }

        before { stub_store_preferences(stock_reservations_enabled: false) }

        it 'does not create a reservation' do
          expect { execute }.not_to change { Spree::StockReservation.count }
          expect(execute).to be_success
        end
      end

      context 'when the variant is a capped pre-order with partial stock' do
        let(:cart) { Spree::Cart.create!(currency: 'USD', email: 'buyer@example.com') }

        before do
          variant.update!(preorderable: true, backorder_limit: 5)
          variant.stock_levels.first.set_count_on_hand(2)
        end

        it 'skips reservation and accepts quantities beyond on-hand stock' do
          result = subject.call(cart: cart, variant: variant, quantity: 5)

          expect(result).to be_success
          expect(Spree::StockReservation.where(cart_id: cart.id)).to be_empty
        end
      end
    end

    context 'with an external pricing provider' do
      let(:store) { @default_store }
      let(:cart) { spree_carts(:other_empty) }
      let(:provider_class) do
        Class.new(Spree::PricingProvider::Base) do
          class << self; attr_accessor :calls; end
          self.calls = 0
          def self.key = 'contract'
          def price_for(context)
            self.class.calls += 1
            Spree::Price.new(variant: context.variant, currency: context.currency, amount: 5)
          end
        end
      end

      before do
        Spree.pricing_providers << provider_class
        stub_store_preferences(store, pricing_provider: 'contract')
      end

      after { Spree.pricing_providers.delete(provider_class) }

      # The second add increments an existing line; the quantity-change
      # callback used to ask the provider again from inside the transaction.
      it 'asks the provider once per add, even when incrementing an existing line' do
        subject.call(cart: cart, variant: variant, quantity: 1)
        provider_class.calls = 0

        subject.call(cart: cart, variant: variant, quantity: 1)

        expect(provider_class.calls).to eq(1)
        expect(cart.line_items.reload.first.price).to eq(5)
        expect(cart.line_items.first.quantity).to eq(2)
      end
    end
  end
end
