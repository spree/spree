require 'spec_helper'

module Spree
  describe Orders::Complete do
    use_record_fixtures

    after { Spree.hooks.unregister('orders.complete.validate') }

    let(:store) { @default_store }
    let(:order) do
      Spree::Order.create(email: 'test@example.com', ship_address: spree_addresses(:home)).tap do |order|
        order.line_items.create!(variant: spree_variants(:large_mug), quantity: 1, price: 10)
      end
    end

    def ten_off_order(**attributes)
      promotion = Spree::Promotion.create!(kind: :automatic, starts_at: 1.hour.ago, store: store, **attributes)
      Spree::Promotion::Actions::CreateAdjustment.create!(promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10))
      promotion
    end

    # Regression: the rollup writes its vocabulary (none/authorized/...) via
    # update_columns, so the model's validation must accept it — otherwise the
    # first derived value poisons the order and completion 422s forever.
    it 'completes an order whose rollup already wrote a derived payment status' do
      draft = spree_orders(:ready_to_ship)
      draft.update_columns(status: 'draft', completed_at: nil, payment_status: 'authorized')

      result = described_class.call(order: draft, payment_pending: true)

      expect(result).to be_success
      expect(draft.reload.status).to eq('placed')
    end

    it 'places a draft with a negotiated line at the negotiated price' do
      draft = spree_orders(:ready_to_ship)
      draft.update_columns(status: 'draft', completed_at: nil)
      line_item = draft.line_items.first
      line_item.update_columns(price: 7.2, price_source: Spree::LineItem::MANUAL_PRICE_SOURCE)

      result = described_class.call(order: draft, payment_pending: true)

      expect(result).to be_success
      expect(line_item.reload.price).to eq(7.2)
      expect(line_item.price_source).to eq('manual')
    end

    it 'places a draft in a three-decimal currency priced to the thousandth' do
      Spree::Market.create!(
        name: 'Market 1',
        default_locale: 'en',
        store: store,
        currency: 'KWD',
        countries: [Spree::Country.by_iso('KW')]
      )
      draft = spree_orders(:ready_to_ship)
      draft.update_columns(status: 'draft', completed_at: nil, currency: 'KWD')
      draft.line_items.first.update_columns(currency: 'KWD', price: BigDecimal('2.125'))
      Spree::Carts::RecalculateTotals.call(cart: draft.reload)

      result = described_class.call(order: draft, payment_pending: true)

      expect(result).to be_success
      expect(draft.reload.status).to eq('placed')
      expect(draft.item_total).to eq(BigDecimal('2.125'))
    end

    it 'processes every payment recorded on a draft, not only the last one' do
      draft = spree_orders(:draft)
      draft.update_columns(status: 'draft', completed_at: nil)
      check_method = Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store)
      first = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: 4,
        response_code: nil
      )
      second = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: draft.total - 4,
        response_code: nil
      )

      result = described_class.call(order: draft)

      expect(result).to be_success
      expect([first.reload.status, second.reload.status]).to all(be_in(%w[pending completed]))
    end

    it 'never charges more than the order total across its payments' do
      draft = spree_orders(:draft)
      draft.update_columns(status: 'draft', completed_at: nil, total: BigDecimal('49.99'))
      check_method = Spree::PaymentMethod::Check.create!(name: 'Check 2', store: store)
      first = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: 40,
        response_code: nil
      )
      second = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: 40,
        response_code: nil
      )

      result = described_class.call(order: draft)

      expect(result).to be_success
      expect(first.reload.amount + second.reload.amount).to eq(BigDecimal('49.99'))
      expect(draft.payments.where(status: %w[pending completed]).sum(:amount)).to eq(BigDecimal('49.99'))
    end

    it 'charges a payment for what a refund on a captured one left owing' do
      draft = spree_orders(:draft)
      draft.update_columns(status: 'draft', completed_at: nil)
      check_method = Spree::PaymentMethod::Check.create!(name: 'Check 3', store: store)
      captured = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: draft.total,
        status: 'completed',
        response_code: nil
      )
      Spree::Refund.create!(
        transaction_id: 'refund-1',
        reason: Spree::RefundReason.create!(name: 'Goodwill 1'),
        status: 'completed',
        payment: captured,
        amount: 10
      )
      draft.update_columns(payment_total: draft.total - 10)
      top_up = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: 10,
        response_code: nil
      )

      result = described_class.call(order: draft)

      expect(result).to be_success
      expect(top_up.reload.status).to be_in(%w[pending completed])
    end

    it 'leaves a payment uncharged once the others cover the order' do
      draft = spree_orders(:draft)
      draft.update_columns(status: 'draft', completed_at: nil)
      check_method = Spree::PaymentMethod::Check.create!(name: 'Check 4', store: store)
      Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: draft.total,
        response_code: nil
      )
      spare = Spree::Payment.create!(
        source: spree_credit_cards(:ready_to_ship),
        order: draft,
        payment_method: check_method,
        amount: 1,
        response_code: nil
      )

      result = described_class.call(order: draft)

      expect(result).to be_success
      expect(spare.reload).to be_checkout
    end

    # V-3876: the API commits what ran before a refusal, so a payment charged
    # first would stay charged on a draft that was never placed.
    describe 'a draft its payments do not cover' do
      let(:draft) do
        spree_orders(:draft).tap { |order| order.update_columns(status: 'draft', completed_at: nil) }
      end
      let(:check_method) { Spree::PaymentMethod::Check.create!(name: 'Check 5', store: store) }
      let!(:payment) do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: draft,
          payment_method: check_method,
          amount: draft.total - 5,
          response_code: nil
        )
      end

      it 'is refused, naming the shortfall, before any payment is charged' do
        result = described_class.call(order: draft)

        expect(result).to be_failure
        expect(result.error.to_s).to eq("The order's payments fall $5.00 short of what it owes at checkout.")
        expect(payment.reload).to be_checkout
        expect(draft.reload.payment_total).to eq(0)
        expect(draft).to be_draft
      end

      it 'charges nothing when the caller holds a transaction open, as the Admin API does' do
        draft.with_lock { described_class.call(order: draft) }

        expect(payment.reload).to be_checkout
        expect(draft.reload.payment_total).to eq(0)
      end

      it 'counts a payment already captured toward the total' do
        Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: draft,
          payment_method: check_method,
          amount: 5,
          status: 'completed',
          response_code: nil
        )

        expect(described_class.call(order: draft)).to be_success
        expect(payment.reload.status).to be_in(%w[pending completed])
      end

      it 'counts a capture the provider has yet to confirm toward the total' do
        awaiting = Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          order: draft,
          payment_method: check_method,
          amount: 5,
          status: 'requested',
          response_code: nil
        )
        Spree::PaymentCaptureEvent.create!(payment: awaiting, amount: 5, status: 'requested', transaction_id: 'capture-1')

        expect(described_class.call(order: draft)).to be_success
      end

      it 'does not count a payment waiting on a void' do
        payment.update_columns(status: 'requested', amount: draft.total)

        result = described_class.call(order: draft)

        expect(result).to be_failure
        expect(draft.reload).to be_draft
      end
    end

    # The path company certificates take: unpinned, it resolves live at credit.
    describe 'tax exemptions' do
      let(:draft) { spree_orders(:ready_to_ship).tap { |o| o.update_columns(status: 'draft', completed_at: nil) } }

      def resolving(claims)
        allow(Spree.tax_resolve_exemptions_service).to receive(:new).
          and_return(instance_double(Spree::Tax::ResolveExemptions,
                                     call: Spree::ServiceModule::Result.new(true, claims, nil)))
      end

      it 'pins the claims the draft was priced with' do
        resolving([Spree::TaxExemption.new(reason_code: 'resale', certificate_number: 'C-1',
                                           country_code: 'US', state_code: 'CA')])

        described_class.call(order: draft, payment_pending: true)

        expect(draft.reload.applied_tax_exemptions.sole).to include(
          'reason_code' => 'resale', 'certificate_number' => 'C-1',
          'country_code' => 'US', 'state_code' => 'CA'
        )
      end

      # An empty list, not nil: nil means "placed before this existed".
      it 'pins an empty list when it claimed nothing' do
        resolving([])

        described_class.call(order: draft, payment_pending: true)

        expect(draft.reload.applied_tax_exemptions).to eq([])
      end
    end

    # Every way an order is placed comes through here, staff and agents
    # completing a draft included, so the sale is filed here.
    describe 'filing the sale with the tax engine' do
      let(:draft) { spree_orders(:ready_to_ship).tap { |o| o.update_columns(status: 'draft', completed_at: nil) } }
      let(:filed) { [] }
      let(:provider) { instance_double(Spree::TaxProvider::Internal, estimate: nil) }

      before do
        allow(provider).to receive(:commit) { |placed| filed << placed }
        allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)
      end

      it 'files the sale once it is placed' do
        described_class.call(order: draft, payment_pending: true)

        expect(filed).to eq([draft])
      end

      it 'still places the order when filing fails' do
        allow(provider).to receive(:commit).and_raise(Spree::Tax::ProviderUnavailable.new('could not be reached'))

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_success
        expect(draft.reload).to be_placed
      end

      it 'leaves the filed sale alone when the completion is replayed' do
        described_class.call(order: draft, payment_pending: true)

        described_class.call(order: draft.reload, payment_pending: true)

        expect(filed).to eq([draft])
      end

      it 'files only once the transaction the caller holds commits' do
        ActiveRecord::Base.transaction do
          described_class.call(order: draft, payment_pending: true)

          expect(filed).to be_empty
        end

        expect(filed).to eq([draft])
      end

      it 'files nothing when the caller rolls the placement back' do
        ActiveRecord::Base.transaction do
          described_class.call(order: draft, payment_pending: true)
          raise ActiveRecord::Rollback
        end

        expect(filed).to be_empty
      end
    end

    describe 'stock' do
      let(:draft) { spree_orders(:ready_to_ship) }
      let(:fulfillment) { draft.fulfillments.first }
      let(:variant) { fulfillment.fulfillment_items.first.variant }
      let(:stock_level) { fulfillment.stock_location.stock_level(variant) }
      let(:quantity) { fulfillment.fulfillment_items.where(variant_id: variant.id).sum(:quantity) }

      before { draft.update_columns(status: 'draft', completed_at: nil) }

      # Placement promises stock; the shelf only empties when the parcel does.
      it 'allocates each fulfillment without touching the shelf' do
        count_on_hand_before = stock_level.reload.count_on_hand

        expect { described_class.call(order: draft, payment_pending: true) }.
          to change { stock_level.reload.allocated_count }.by(quantity)

        expect(stock_level.reload.count_on_hand).to eq(count_on_hand_before)
      end

      it 'records the fulfillment and its order on the movement' do
        described_class.call(order: draft, payment_pending: true)

        movement = stock_level.stock_movements.allocated.last
        expect(movement.fulfillment).to eq(fulfillment)
        expect(movement.order).to eq(draft)
        expect(movement.quantity).to eq(quantity)
      end
    end

    # A buyer who switched method, or checked out in a second tab, leaves a
    # session behind that could still be paid after placement (V-3726).
    describe 'payment sessions left unused' do
      let(:draft) { spree_orders(:ready_to_ship) }
      let!(:unused_session) do
        Spree::PaymentSessions::Bogus.create!(
          order: draft,
          payment_method: spree_payment_methods(:credit_card),
          status: 'pending',
          amount: draft.total,
          currency: 'USD',
          external_id: 'bogus_1',
          external_data: { 'client_secret' => 'bogus_secret_1' }
        )
      end

      before { draft.update_columns(status: 'draft', completed_at: nil) }

      it 'queues their cancellation' do
        expect { described_class.call(order: draft, payment_pending: true) }.
          to have_enqueued_job(Spree::Payments::CancelUnusedSessionsJob).with(draft.id)
      end

      it 'queues nothing when every session settled a payment' do
        draft.payments.first.update_columns(response_code: unused_session.external_id)

        expect { described_class.call(order: draft, payment_pending: true) }.
          not_to have_enqueued_job(Spree::Payments::CancelUnusedSessionsJob)
      end
    end

    it 'is idempotent — an already placed order halts successfully with no side effects' do
      order.update_columns(completed_at: Time.current, status: 'placed')

      expect(order).not_to receive(:touch)
      result = described_class.call(order: order)

      expect(result).to be_success
      expect(result.value).to eq(order)
    end

    it 'refuses a canceled order' do
      order.update_columns(status: 'canceled', canceled_at: Time.current)

      expect(described_class.call(order: order)).to be_failure
    end

    describe 'a staff draft holding a limited promotion' do
      let(:draft) { spree_orders(:draft) }
      let(:promotion) { ten_off_order(name: 'Spring sale', usage_limit: 2) }

      before do
        promotion.activate(order: draft)
        draft.recalculate_totals!
        expect(draft.discounts.where(promotion_id: promotion.id)).to be_present
      end

      it 'places it while a redemption is left' do
        promotion.update_column(:usage_limit, 1)

        expect(described_class.call(order: draft, payment_pending: true)).to be_success
      end

      it 'refuses it once another order took the last redemption' do
        other_order = spree_orders(:other_draft)
        promotion.activate(order: other_order)
        other_order.recalculate_totals!
        other_order.update_columns(status: 'placed', completed_at: Time.current)
        promotion.update_column(:usage_limit, 1)

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to include('Spring sale')
        expect(draft.reload).to be_draft
      end

      it 'places it while another staff draft holding the promotion is unplaced' do
        other_draft = spree_orders(:other_draft)
        promotion.activate(order: other_draft)
        other_draft.recalculate_totals!
        promotion.update_column(:usage_limit, 1)

        expect(described_class.call(order: draft, payment_pending: true)).to be_success

        result = described_class.call(order: other_draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to include('Spring sale')
        expect(other_draft.reload).to be_draft
      end

      it 'recounts the promotion when a staff draft is placed through the deprecated Order#finalize!' do
        other_order = spree_orders(:other_draft)
        promotion.activate(order: other_order)
        other_order.recalculate_totals!
        other_order.update_columns(status: 'placed', completed_at: Time.current)
        promotion.update_column(:usage_limit, 1)
        expect(Spree::Deprecation).to receive(:warn).with(/finalize! is deprecated/)

        result = draft.finalize!

        expect(result).to be_failure
        expect(draft.reload).to be_draft
      end

      it 'refuses it when the promotion was added after the promotion lock was taken' do
        allow(Spree::Promotion).to receive(:lock_redemptions_for).with(draft).and_return([])

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to include('changed while it was being completed')
        expect(draft.reload).to be_draft
      end

      # Under MySQL's repeatable read, the order's first read fixes what the
      # recheck sees, so it must come after the promotion lock.
      it 'locks the promotions before it reads the order' do
        expect(Spree::Promotion).to receive(:lock_redemptions_for).with(draft).ordered.and_call_original
        expect(draft).to receive(:with_lock).ordered.and_call_original

        expect(described_class.call(order: draft, payment_pending: true)).to be_success
      end
    end

    describe 'a staff draft holding a once-per-customer promotion' do
      let(:customer) { spree_customers(:jane) }
      let(:draft) { spree_orders(:draft).tap { |order| order.update!(customer: customer) } }
      let(:promotion) do
        ten_off_order(name: 'Welcome').tap do |promotion|
          promotion.rules << Spree::Promotion::Rules::OneUsePerUser.new
        end
      end

      before do
        promotion.activate(order: draft)
        draft.recalculate_totals!
        expect(draft.discounts.where(promotion_id: promotion.id)).to be_present
      end

      it "refuses it while the customer's checkout holding the promotion is being completed" do
        checkout = spree_orders(:other_draft).tap { |order| order.update!(customer: customer) }
        promotion.activate(order: checkout)
        checkout.recalculate_totals!
        checkout.update_columns(cart_id: spree_carts(:empty).id, status: 'draft', completed_at: nil)

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to include('Welcome')
      end
    end

    describe 'market availability' do
      let(:draft) { spree_orders(:draft) }
      let(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          currency: 'USD',
          default_locale: 'en',
          store: store,
          name: 'Europe'
        )
      end

      before { draft.update_columns(market_id: market.id) }

      context 'when the draft ships inside the market' do
        before { draft.ship_address.update_columns(country_code: market.market_countries.first.country_code) }

        it 'refuses to place a staff draft holding a product its market excludes' do
          draft.line_items.first.product.update!(market_availability: 'all_except', market_ids: [market.id])

          result = described_class.call(order: draft, payment_pending: true)

          expect(result).to be_failure
          expect(result.error.to_s).to include('is not available in Europe')
          expect(draft.reload).to be_draft
        end

        it 'places it when every product is sold in its market' do
          expect(described_class.call(order: draft, payment_pending: true)).to be_success
        end
      end

      # Otherwise staff could pick a market that sells the product and ship
      # it into one that does not.
      it 'refuses to place a staff draft shipping outside its market' do
        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to include('cannot be shipped to United States')
        expect(draft.reload).to be_draft
      end
    end

    # Checkout's requirements refuse an empty cart; a staff draft reaches here
    # without them, and would place a 0.00 order and email the customer.
    describe 'items' do
      let(:empty_draft) { Spree::Order.create!(store: store, email: 'test@example.com', status: 'draft') }

      it 'refuses to place a draft with no items' do
        result = described_class.call(order: empty_draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to eq('Add at least one item to the order')
        expect(empty_draft.reload).to be_draft
        expect(empty_draft.completed_at).to be_nil
      end

      it 'does not announce the refused placement', :events do
        expect(empty_draft).not_to receive(:publish_event).with('order.placed', anything, anything)

        described_class.call(order: empty_draft, payment_pending: true, notify_customer: true)
      end
    end

    # Checkout's requirements refuse a cart with no shipping address; a staff
    # draft reaches here without them.
    describe 'shipping address' do
      let(:draft) { spree_orders(:draft) }

      # Something in the store ships to an address, so goods need one.
      before do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          store: store
        )
      end

      it 'refuses to place a draft that ships with no shipping address' do
        draft.update_columns(ship_address_id: nil)

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to eq('Shipping address is required')
        expect(draft.reload).to be_draft
      end

      it 'places a digital-only draft with no shipping address' do
        product = spree_products(:shirt)
        product.update!(delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(name: 'Digital', store: store))
        digital = Spree::Order.create!(store: store, email: 'test@example.com', status: 'draft')
        Spree::LineItem.create!(quantity: 1, price: 10, order: digital, variant: product.default_variant)

        result = described_class.call(order: digital.reload, payment_pending: true)

        expect(result).to be_success
        expect(digital.reload).to be_placed
      end

      it 'places a pickup draft with no shipping address' do
        pickup = Spree::Order.create!(store: store, email: 'test@example.com', status: 'draft',
                                      preferred_stock_location: Spree::StockLocation.create!(
                                        name: 'Location 1',
                                        country_code: 'US',
                                        state_code: 'NY',
                                        active: true,
                                        backorderable_default: true,
                                        propagate_all_variants: false,
                                        pickup_enabled: true
                                      ))
        Spree::LineItem.create!(quantity: 1, price: 10, order: pickup, variant: spree_products(:shirt).default_variant)

        result = described_class.call(order: pickup.reload, payment_pending: true)

        expect(result).to be_success
        expect(pickup.reload).to be_placed
      end

      # A shipping warehouse named as a routing preference is not pickup.
      it 'refuses a draft preferring a warehouse without pickup and no shipping address' do
        shipped = Spree::Order.create!(store: store, email: 'test@example.com', status: 'draft',
                                       preferred_stock_location: Spree::StockLocation.create!(
                                         name: 'Location 2',
                                         country_code: 'US',
                                         state_code: 'NY',
                                         active: true,
                                         backorderable_default: true,
                                         propagate_all_variants: false,
                                         pickup_enabled: false
                                       ))
        Spree::LineItem.create!(quantity: 1, price: 10, order: shipped, variant: spree_products(:shirt).default_variant)

        result = described_class.call(order: shipped.reload, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to eq('Shipping address is required')
        expect(shipped.reload).to be_draft
      end
    end

    describe 'the validate hook' do
      let(:order) { spree_orders(:draft) }

      it 'lets a handler refuse the placement' do
        Spree.hooks.register('orders.complete.validate') { |workflow| workflow.reject!('quote changed') }

        result = described_class.call(order: order, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.to_s).to eq('quote changed')
        expect(order.reload).to be_draft
        expect(order.completed_at).to be_nil
      end

      it 'is skipped when the caller already ran its own veto, as checkout does' do
        Spree.hooks.register('orders.complete.validate') { |workflow| workflow.reject!('never') }

        result = described_class.call(order: order, payment_pending: true, validated: true)

        expect(result).to be_success
        expect(order.reload).to be_placed
      end

      it 'runs under the order lock, before placement' do
        locked = false
        allow(order).to receive(:with_lock).and_wrap_original do |original, *args, &block|
          original.call(*args) do
            locked = true
            block.call
          end
        end
        seen = nil
        Spree.hooks.register('orders.complete.validate') { |workflow| seen = [locked, workflow.order.placed?] }

        described_class.call(order: order, payment_pending: true)

        expect(seen).to eq([true, false])
      end
    end

    # Two completions racing: the second waits on the lock while the first
    # places the order, then must not place it, or announce it, again.
    it 'neither places nor announces again an order another completion placed first' do
      order = spree_orders(:draft)
      allow(order).to receive(:with_lock).and_wrap_original do |original, *args, &block|
        Spree::Order.where(id: order.id).update_all(status: 'placed', completed_at: Time.current)
        original.call(*args, &block)
      end
      handler_ran = false
      Spree.hooks.register('orders.complete.validate') { handler_ran = true }

      expect(order).not_to receive(:publish_event)
      result = described_class.call(order: order, payment_pending: true)

      expect(result).to be_success
      expect(result.value).to eq(order)
      expect(handler_ran).to be(false)
    end

    it 'does not place again an order another completion placed and someone canceled while it waited' do
      order = spree_orders(:draft)
      allow(order).to receive(:with_lock).and_wrap_original do |original, *args, &block|
        Spree::Order.where(id: order.id).update_all(status: 'canceled', completed_at: Time.current, canceled_at: Time.current)
        original.call(*args, &block)
      end

      result = described_class.call(order: order, payment_pending: true)

      expect(result).to be_success
      expect(order.reload).to be_canceled
    end

    it 'sets completed_at and places the order' do
      result = described_class.call(order: order)

      expect(result).to be_success
      expect(order.completed_at).to be_present
      expect(order.status).to eq('placed')
    end

    it 'finalizes every fulfillment' do
      order.shipments.each do |shipment| # rubocop:disable RSpec/IteratedExpectation
        expect(shipment).to receive(:update!)
        expect(shipment).to receive(:finalize!)
      end
      described_class.call(order: order)
    end

    it 'decreases the stock for each variant in the fulfillments' do
      order.shipments.each do |shipment|
        expect(shipment.stock_location).to receive(:decrease_stock_for_variant)
      end
      described_class.call(order: order)
    end

    it 'leaves the fulfillment unfulfilled until someone hands it over' do
      Spree::Fulfillment.create(order: order, stock_location: Spree::StockLocation.create!(
        name: 'Location 3',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      ))
      order.shipments.reload

      allow(order).to receive_messages(paid?: true, complete?: true)
      described_class.call(order: order)
      order.reload

      expect(order.shipment_state).to eq('unfulfilled')
    end

    it 'does not sell inventory units if track_inventory_levels is false' do
      stub_store_preferences(track_inventory_levels: false)
      expect(Spree::FulfillmentItem).not_to receive(:sell_units)
      described_class.call(order: order)
    end

    it 'freezes adjustment recalculation (order-level freeze)' do
      described_class.call(order: order)

      expect(Spree::Adjusters::Promotion).not_to receive(:adjust)
      order.recalculate_totals!
    end

    context 'order is considered risky' do
      before do
        allow_any_instance_of(Spree::Order).to receive_messages(is_risky?: true)
      end

      it 'changes state to risky', :events do
        expect { described_class.call(order: order) }.to change { order.reload.considered_risky }.to(true)
      end

      context 'and order is approved' do
        before do
          allow_any_instance_of(Spree::Order).to receive_messages(approved?: true)
        end

        it 'leaves the order placed' do
          described_class.call(order: order)
          expect(order.status).to eq 'placed'
        end
      end
    end

    context 'events', :events do
      let(:order) { spree_orders(:draft) }

      it 'publishes order.placed with the deprecated order.completed alias' do
        expect(order).to receive(:publish_event).with('order.placed', kind_of(Hash), hash_including(:notify_customer)).at_least(:once)
        expect(order).to receive(:publish_event).with('order.completed', kind_of(Hash), hash_including(:notify_customer, deprecated_alias_of: 'order.placed')).at_least(:once)
        allow(order).to receive(:publish_event).with(anything)
        allow(order).to receive(:publish_event).with(anything, anything)

        described_class.call(order: order, payment_pending: true)
      end

      it 'enqueues RefreshMetricsJob for each product in the order' do
        product_count = order.line_items.map { |line_item| line_item.variant.product_id }.uniq.count

        expect do
          described_class.call(order: order, payment_pending: true)
          perform_enqueued_jobs(only: Spree::Events::SubscriberJob)
        end.to have_enqueued_job(Spree::Products::RefreshMetricsJob).exactly(product_count).times
      end
    end

    # The files-ready email subscribes to order.placed and bails when the order
    # has no links, so link creation moving after the publish would turn into
    # silence rather than a failure. Pin the ordering here.
    describe 'digital links and order.placed' do
      let(:digital_variant) { spree_variants(:large_hoodie) }
      let!(:digital_asset) do
        Spree::DigitalAsset.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          variant: digital_variant
        )
      end

      before do
        order.line_items.create!(variant: digital_variant, quantity: 2, price: 10)
        order.recalculate_totals!
      end

      it 'has created the links by the time order.placed fires' do
        links_at_publish = nil

        allow_any_instance_of(Spree::Order).to receive(:publish_event).and_wrap_original do |original, *args|
          links_at_publish ||= original.receiver.digital_links.count if args.first == 'order.placed'
          original.call(*args)
        end

        described_class.call(order: order, payment_pending: true)

        expect(links_at_publish).to eq(2)
      end
    end

    context 'order is not considered risky' do
      before do
        allow(order).to receive_messages(is_risky?: false)
      end

      it 'sets completed_at' do
        described_class.call(order: order)
        expect(order.completed_at).to be_present
      end
    end

    # An order raised from the admin never passes through a cart, so this is
    # the only place its sale gets filed under whoever made it.
    describe 'filing the sale under its seller' do
      let(:seller) do
        Spree::Seller.create!(
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store,
          name: 'Sparks Audio'
        )
      end
      let(:other_seller) do
        Spree::Seller.create!(
          status: 'approved',
          terms_accepted_at: Time.current,
          store: store,
          name: 'Quill Books'
        )
      end

      # A draft order of two items raised in the back office, whose sellers the
      # caller decides. Nil is the operator's own goods.
      def draft_for(*sellers, paid: true)
        draft = spree_orders(:ready_to_ship_pair)
        draft.update_columns(status: 'draft', completed_at: nil, payment_status: nil)
        draft.line_items.reload.each_with_index do |line_item, index|
          assigned = sellers[index]
          line_item.variant.update!(seller: assigned)
          line_item.update_columns(seller_id: assigned&.id)
        end
        draft.reload.recalculate_totals!
        draft.payments.destroy_all
        # Settled before the division, as the money always is: the operator
        # took one payment against the whole order.
        if paid
          Spree::Payment.create!(
            payment_method: spree_payment_methods(:credit_card),
            source: spree_credit_cards(:ready_to_ship),
            response_code: 'BGS-12',
            order: draft,
            status: 'completed',
            amount: draft.reload.total
          )
        end
        draft.reload
      end

      # The group event is what confirms the customer, so an operator
      # completing a draft quietly must not be answered with an email.
      it 'carries a silent completion onto the group event', :events do
        draft = draft_for(seller, other_seller)
        metadatas = []
        allow(Spree::Events).to receive(:publish) do |name, _payload, metadata|
          metadatas << metadata if name == 'order_group.completed'
        end

        described_class.call(order: draft, notify_customer: false)

        expect(metadatas.size).to eq(1)
        expect(metadatas.first[:notify_customer]).to be false
      end

      it 'leaves an ordinary division free to confirm the purchase', :events do
        draft = draft_for(seller, other_seller)
        metadatas = []
        allow(Spree::Events).to receive(:publish) do |name, _payload, metadata|
          metadatas << metadata if name == 'order_group.completed'
        end

        described_class.call(order: draft)

        expect(metadatas.first[:notify_customer]).to be_nil
      end

      it 'stamps a single seller onto the order' do
        draft = draft_for(seller, seller)

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_success
        expect(result.value).to be_a(Spree::Order)
        expect(draft.reload.seller_id).to eq(seller.id)
        expect(Spree::OrderGroup.count).to eq(0)
      end

      it 'leaves the operator\'s own order without a seller' do
        draft = draft_for(nil, nil)

        described_class.call(order: draft, payment_pending: true)

        expect(draft.reload.seller_id).to be_nil
        expect(Spree::OrderGroup.count).to eq(0)
      end

      it 'validates the purchase once, not each order the division places' do
        draft = draft_for(seller, other_seller)
        validated = []
        Spree.hooks.register('orders.complete.validate') { |workflow| validated << workflow.order.id }

        described_class.call(order: draft, payment_pending: true)

        expect(validated).to eq([draft.id])
      end

      it 'divides an order holding two sellers goods into one order each' do
        draft = draft_for(seller, other_seller)

        result = described_class.call(order: draft, payment_pending: true)

        expect(result).to be_success
        group = result.value
        expect(group).to be_a(Spree::OrderGroup)
        expect(group.orders.reload.map(&:seller_id)).to match_array([seller.id, other_seller.id])
        expect(group.orders.map(&:status).uniq).to eq(['placed'])
      end

      # The customer authorised one amount, so the children's totals have to
      # add back up to it rather than each being re-derived.
      it 'keeps the children totalling what the order was worth' do
        draft = draft_for(seller, other_seller)
        expected_total = draft.total

        group = described_class.call(order: draft, payment_pending: true).value

        expect(group.orders.reload.sum(&:total)).to eq(expected_total)
      end

      it 'records each child\'s share of the payment' do
        draft = draft_for(seller, other_seller)
        expected_total = draft.total

        group = described_class.call(order: draft, payment_pending: true).value

        expect(group.payment_splits.sum(:authorized_amount)).to eq(expected_total)
      end

      # Invoice-later has no money to apportion, so there are no shares to
      # write — and every child must still place and roll up a status rather
      # than stalling on payment nobody made.
      it 'divides an unpaid invoice-later order with no shares to record' do
        draft = draft_for(seller, other_seller, paid: false)

        group = described_class.call(order: draft, payment_pending: true).value

        expect(group.orders.reload.count).to eq(2)
        expect(group.payment_splits).to be_empty
        expect(group.orders.map(&:status).uniq).to eq(['placed'])
        expect(group.orders.map(&:payment_status).uniq).to eq(['none'])
      end

      it 'commissions each seller on their own order', :events do
        Spree::CommissionRate.create!(name: 'Commission rate 1', kind: 'percentage', store: store, value: 15)
        draft = draft_for(seller, other_seller)

        group = described_class.call(order: draft, payment_pending: true).value

        expect(Spree::CommissionLine.pluck(:seller_id)).to match_array([seller.id, other_seller.id])
        expect(group.orders.reload.map { |child| child.reload.commission_total }).to all(be_positive)
      end

      # The division adopts this order, so the flag the caller set on it in
      # memory has to survive — a freshly loaded child would silently email a
      # customer the operator asked not to notify.
      it 'keeps a silent completion silent when the order divides', :events do
        draft = draft_for(seller, other_seller)
        notified = []
        allow_any_instance_of(Spree::Order).to receive(:publish_event).and_wrap_original do |original, *args|
          notified << original.receiver.notify_customer if args.first == 'order.placed'
          original.call(*args)
        end

        described_class.call(order: draft, payment_pending: true, notify_customer: false)

        expect(notified).to all(be(false))
      end

      # A division interrupted after the first child was placed leaves siblings
      # in draft; nothing else ever places them, so the replay must.
      it 'places a sibling left behind by an interrupted division' do
        draft = draft_for(seller, other_seller)
        group = described_class.call(order: draft, payment_pending: true).value
        stranded = group.orders.reload.order(:id).last
        stranded.update_columns(status: 'draft', completed_at: nil)

        described_class.call(order: draft.reload, payment_pending: true)

        expect(stranded.reload.status).to eq('placed')
      end

      # Nothing retries a webhook that was never published.
      it 'announces the group on a replay that had nothing left to place', :events do
        draft = draft_for(seller, other_seller)
        described_class.call(order: draft, payment_pending: true)

        announced = 0
        allow_any_instance_of(Spree::OrderGroup).to receive(:publish_event) do |_, name, *|
          announced += 1 if name == 'order_group.completed'
        end

        described_class.call(order: draft.reload, payment_pending: true)

        expect(announced).to eq(1)
      end

      # The run that placed it announced it, with its own notify_customer; the
      # one that waited on the lock has nothing to add and no such flag.
      it 'does not announce the group again from a completion that lost the race', :events do
        draft = draft_for(seller, other_seller)
        waiting = Spree::Order.find(draft.id)
        described_class.call(order: draft, payment_pending: true, notify_customer: false)

        announced = 0
        allow_any_instance_of(Spree::OrderGroup).to receive(:publish_event) do |_, name, *|
          announced += 1 if name == 'order_group.completed'
        end

        result = described_class.call(order: waiting, payment_pending: true)

        expect(result.value).to be_a(Spree::OrderGroup)
        expect(announced).to eq(0)
      end

      it 'divides once when the completion is replayed' do
        draft = draft_for(seller, other_seller)
        described_class.call(order: draft, payment_pending: true)

        expect { described_class.call(order: draft.reload, payment_pending: true) }.
          not_to change(Spree::OrderGroup, :count)
      end

      # A retried completion must not report one seller's order where the
      # first run reported the whole purchase.
      it 'answers a replay with the group it made the first time' do
        draft = draft_for(seller, other_seller)
        group = described_class.call(order: draft, payment_pending: true).value

        replayed = described_class.call(order: draft.reload, payment_pending: true)

        expect(replayed).to be_success
        expect(replayed.value).to eq(group)
      end
    end
  end
end
