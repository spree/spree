require 'spec_helper'

module Spree
  describe Carts::Complete do
    use_record_fixtures

    let(:store) { @default_store }

    # Payment-covered cart, one completion attempt away from an order.
    let(:ready_cart) { spree_carts(:ready_to_complete) }

    # The same with a second line, still paid in full.
    def two_line_cart
      cart = spree_carts(:ready_to_complete)
      Spree::LineItem.create!(cart: cart, variant: spree_variants(:shirt), quantity: 1, price: 10)
      cart.reload.rebuild_fulfillments!
      cart.recalculate_totals!
      cart.payments.sole.update!(amount: cart.reload.total)
      cart.reload
    end

    # The split partitions on this column, so it has to survive the copy from
    # cart line to order line — and be right at the moment of placement, since
    # the catalog can change hands while an item sits in a cart.
    describe 'the seller snapshot' do
      let(:seller) { Spree::Seller.create!(store: store, name: 'Sparks Audio') }

      it 'carries onto the order lines' do
        ready_cart.line_items.each do |line_item|
          line_item.variant.product.update!(seller: seller)
          line_item.update!(seller: seller)
        end

        result = described_class.call(cart: ready_cart)

        expect(result).to be_success
        expect(result.value.line_items.map(&:seller_id).uniq).to eq([seller.id])
      end

      it 'leaves first-party lines without a seller' do
        result = described_class.call(cart: ready_cart)

        expect(result.value.line_items.map(&:seller_id).uniq).to eq([nil])
      end
    end

    describe 'gift card recipients' do
      it 'travel with their line onto the order' do
        line_item = ready_cart.line_items.first
        line_item.product.update_column(:gift_card, true)
        line_item.reload.assign_gift_card_recipient(email: 'friend@example.com', message: 'Enjoy', send_at: 2.days.from_now)

        order = described_class.call(cart: ready_cart).value

        recipient = order.line_items.find_by(variant_id: line_item.variant_id).gift_card_recipient
        expect(recipient).to have_attributes(email: 'friend@example.com', message: 'Enjoy', store_id: store.id)
        expect(recipient.send_at).to be_within(1.second).of(line_item.gift_card_recipient.send_at)
      end
    end

    describe 'the three-phase pipeline' do
      subject { described_class.call(cart: ready_cart) }

      it 'completes the cart into a placed order' do
        result = subject

        expect(result).to be_success
        order = result.value
        expect(order).to be_a(Spree::Order)
        expect(order.status).to eq('placed')
        expect(order.completed_at).to be_present
        expect(order.cart_id).to eq(ready_cart.id)
        expect(ready_cart.reload.completed_at).to be_present
        expect(ready_cart.completing_at).to be_nil
      end

      it 'copies line items, fulfillments and addresses — never sharing rows' do
        order = subject.value

        expect(order.line_items.count).to eq(ready_cart.line_items.count)
        expect(order.line_items.ids).not_to match_array(ready_cart.line_items.ids)
        expect(order.fulfillments.count).to eq(ready_cart.reload.fulfillments.count)
        expect(order.ship_address_id).not_to eq(ready_cart.ship_address_id)
        expect(order.email).to eq(ready_cart.email)
        expect(order.token).to eq(ready_cart.token)
      end

      # The order's addresses record where the parcel went. Filing them in the
      # buyer's address book gave them two fresh copies of an address they had
      # already saved, on every single order.
      it 'leaves the addresses it copies out of the buyer\'s address book' do
        customer = spree_customers(:jane)
        ready_cart.update!(customer: customer)
        ready_cart.ship_address.update!(owner: customer)
        ready_cart.bill_address.update!(owner: customer)

        expect { subject }.not_to change { customer.reload.addresses.count }

        order = Spree::Order.find_by(cart_id: ready_cart.id)
        expect(order.ship_address.owner).to be_nil
        expect(order.bill_address.owner).to be_nil
        expect(order.ship_address.address1).to eq(ready_cart.ship_address.address1)
      end

      it 'is idempotent — replay returns the same order' do
        first = subject.value
        replay = described_class.call(cart: ready_cart.reload)

        expect(replay).to be_success
        expect(replay.value.id).to eq(first.id)
        expect(Spree::Order.where(cart_id: ready_cart.id).count).to eq(1)
      end

      it 'refuses a cart whose token was replaced before the lock was taken' do
        allow(ready_cart).to receive(:with_lock).and_wrap_original do |original, *args, &block|
          Spree::Cart.where(id: ready_cart.id).update_all(token: 'replaced-token')
          original.call(*args, &block)
        end

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('cart_token_replaced')
        expect(Spree::Order.where(cart_id: ready_cart.id)).to be_empty
      end

      it 'does not hand the order to a caller whose token was replaced before it completed' do
        stale = Spree::Cart.find(ready_cart.id)
        described_class.call(cart: ready_cart)
        Spree::Cart.where(id: ready_cart.id).update_all(token: 'replaced-token')

        result = described_class.call(cart: stale)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('cart_token_replaced')
      end

      it 'rejects a concurrent completion in flight' do
        ready_cart.update_columns(completing_at: Time.current)

        result = described_class.call(cart: ready_cart)
        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('completion_in_progress')
      end

      # The fence that keeps a paid cart from changing must not keep it from
      # completing — that is the one thing left for it to do.
      it 'completes a cart whose payment session has settled' do
        Spree::PaymentSessions::Bogus.create!(
          payment_method: spree_payment_methods(:credit_card),
          external_id: 'bogus_1',
          external_data: { 'client_secret' => 'bogus_secret_1' },
          status: 'pending',
          currency: 'USD',
          cart: ready_cart,
          amount: ready_cart.total
        ).update_column(:status, 'completed')
        expect(ready_cart.reload).to be_completion_claimed

        expect(subject).to be_success
        expect(ready_cart.reload.completed_at).to be_present
      end

      # A return that failed leaves the payment on the cart, to be retried;
      # placing the order with it would let the retry refund the order's money.
      it 'does not place the order with a payment Spree is returning' do
        ready_cart.payments.valid.each(&:mark_unapplied!)

        result = subject

        expect(result).to be_failure
        expect(Spree::Order.where(cart_id: ready_cart.id)).to be_empty
        expect(ready_cart.reload.completed_at).to be_nil
        expect(ready_cart.payments.valid).to all(be_unapplied)
      end

      # The buyer pays again by other means while a failed return is retried.
      it 'places the order with a replacement payment while one Spree is returning still stands' do
        ready_cart.payments.each(&:destroy!)
        returning = Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-1',
          cart: ready_cart,
          order: nil,
          payment_method: Spree::PaymentMethod.first,
          amount: ready_cart.total,
          status: 'completed'
        )
        returning.mark_unapplied!
        ready_cart.refresh_payment_total!
        replacement = Spree::Payment.create!(
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-2',
          cart: ready_cart.reload,
          order: nil,
          payment_method: Spree::PaymentMethod.first,
          amount: ready_cart.total
        )

        result = described_class.call(cart: ready_cart.reload)

        expect(result).to be_success
        expect(replacement.reload.status).to be_in(%w[pending completed])
        expect(returning.reload).to be_unapplied
      end

      it 'takes over a stale completion lock' do
        ready_cart.update_columns(completing_at: 10.minutes.ago)

        expect(subject).to be_success
      end

      it 'returns cart_changed on expected_total drift' do
        result = described_class.call(cart: ready_cart, expected_total: ready_cart.total + 5)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('cart_changed')
        expect(ready_cart.reload.completed_at).to be_nil
      end

      it 'returns structured validation errors when requirements are unmet' do
        ready_cart.update_columns(email: nil)

        result = described_class.call(cart: ready_cart)
        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('validation_failed')
        expect(result.error.value[:errors]).to be_present
      end

      it 'rejects a variant discontinued after it entered the cart' do
        ready_cart.line_items.first.variant.update_columns(discontinue_on: 1.minute.ago)

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('validation_failed')
        expect(result.error.value[:errors].map { |error| error[:code] }).to include('discontinued')
      end
    end

    describe 'gift card' do
      let(:customer) { spree_customers(:jane) }
      let(:cart) { spree_carts(:ready_for_delivery).tap { |cart| cart.update!(customer: customer) } }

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

      context 'when the gift card fully covers the order' do
        let(:gift_card) { Spree::GiftCard.create!(store: store, amount: cart.total, customer: customer) }
        let(:ready_cart) do
          cart.apply_gift_card(gift_card)
          cart.reload
        end

        it 'carries the gift card onto the completed order' do
          order = described_class.call(cart: ready_cart).value

          expect(order.gift_card_id).to eq(gift_card.id)
          expect(order.gift_card).to eq(gift_card)
          expect(order.gift_card_total).to eq(ready_cart.total)
        end

        it 'redeems the gift card when the order is placed' do
          expect { described_class.call(cart: ready_cart) }
            .to change { gift_card.reload.status }.from('active').to('redeemed')

          expect(gift_card.amount_used).to eq(ready_cart.total)
          expect(gift_card.redeemed_at).to be_present
        end
      end

      context 'when the gift card covers only part of the total' do
        let(:gift_card) { Spree::GiftCard.create!(store: store, amount: cart.total + 1, customer: customer) }
        let(:ready_cart) do
          cart.apply_gift_card(gift_card)
          cart.reload
        end

        it 'marks the gift card partially redeemed' do
          expect { described_class.call(cart: ready_cart) }
            .to change { gift_card.reload.status }.from('active').to('partially_redeemed')

          order = Spree::Order.find_by(cart_id: ready_cart.id)
          expect(order.gift_card_id).to eq(gift_card.id)
          expect(order.gift_card_total).to eq(ready_cart.total)
          expect(gift_card.amount_used).to eq(ready_cart.total)
          expect(gift_card.redeemed_at).to be_nil
        end
      end
    end

    describe 'store credit applied, removed and applied again' do
      let(:customer) { spree_customers(:jane) }
      let(:cart) { spree_carts(:ready_for_delivery).tap { |cart| cart.update!(customer: customer) } }
      let!(:store_credit) do
        Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          store: store,
          customer: customer,
          amount: 100
        )
      end

      before do
        unless Spree::PaymentMethod::StoreCredit.exists?
          Spree::PaymentMethod::StoreCredit.create!(
            name: 'Store Credit 2',
            auto_capture: true,
            store: store
          )
        end
        cart.recalculate_totals!
        Spree::StoreCredits::Apply.call(order: cart)
        Spree::StoreCredits::Remove.call(order: cart)
        Spree::StoreCredits::Apply.call(order: cart.reload)
      end

      it 'places the order with one completed store credit payment' do
        result = described_class.call(cart: cart.reload)

        expect(result).to be_success
        order = result.value
        expect(order.status).to eq('placed')
        expect(order.payments.store_credits.completed.sum(:amount)).to eq(order.total)
        expect(order.payments.store_credits.where.not(status: 'invalid').count).to eq(1)
        expect(store_credit.reload.amount_used).to eq(order.total)
        expect(store_credit.amount_authorized).to eq(0)
      end
    end

    describe 'tax lifecycle' do
      it 'tells the tax engine the sale is final' do
        provider = instance_double(Spree::TaxProvider::Internal, estimate: nil, commit: nil)
        allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)

        order = described_class.call(cart: ready_cart).value

        expect(provider).to have_received(:commit).with(order)
      end

      # An engine that cannot answer must not read to a customer as a broken
      # checkout: before this, the exception escaped as a 500 and a storefront
      # could not tell an outage from a platform bug.
      it 'refuses the sale when the tax engine cannot be reached' do
        # Built before the stub: creating a line item estimates tax, so a
        # provider that raises would take the set-up down instead of the sale.
        cart = ready_cart
        provider = instance_double(Spree::TaxProvider::Internal, commit: nil)
        allow(provider).to receive(:estimate).
          and_raise(Spree::Tax::ProviderUnavailable.new('could not be reached', provider_key: 'probe'))
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)

        result = described_class.call(cart: cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('tax_provider_unavailable')
        # The endpoint and the transport stay out of the response.
        expect(result.error.value[:message]).not_to include('could not be reached')
        expect(cart.reload).not_to be_completed
      end

      # The other half of the split: the engine answered and said no, so there
      # is nothing to retry and its own message is what the customer needs.
      it 'passes on what the engine said when it refuses the calculation' do
        cart = ready_cart
        provider = instance_double(Spree::TaxProvider::Internal, commit: nil)
        allow(provider).to receive(:estimate).and_raise(
          Spree::Tax::CalculationRefused.new('Zip is not valid for the state.', provider_key: 'probe')
        )
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)

        result = described_class.call(cart: cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('tax_calculation_refused')
        expect(result.error.value[:message]).to eq('Zip is not valid for the state.')
      end

      # A wallet's billing address arrives with the payment, so the engine can
      # first see it, or first be asked, after the buyer was charged.
      [
        Spree::Tax::CalculationRefused.new('Zip is not valid for the state.', provider_key: 'probe'),
        Spree::Tax::ProviderUnavailable.new('could not be reached', provider_key: 'probe')
      ].each do |tax_error|
        it "places a paid cart at the tax it was paid at on #{tax_error.class.name.demodulize}" do
          cart = ready_cart
          paid_total = cart.total
          Spree::PaymentSessions::Bogus.create!(
            payment_method: spree_payment_methods(:credit_card),
            external_id: 'bogus_2',
            external_data: { 'client_secret' => 'bogus_secret_2' },
            status: 'pending',
            currency: 'USD',
            cart: cart,
            amount: paid_total
          ).update_column(:status, 'completed')
          provider = instance_double(Spree::TaxProvider::Internal, commit: nil)
          allow(provider).to receive(:estimate).and_raise(tax_error)
          allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)
          allow(Rails.error).to receive(:report).and_call_original

          result = described_class.call(cart: cart.reload)

          expect(result).to be_success
          expect(result.value).to be_completed
          expect(result.value.total).to eq(paid_total)
          expect(Rails.error).to have_received(:report).with(tax_error, hash_including(source: 'spree.checkout'))
        end
      end

      # The opposite call: the sale has happened and been paid for, so refusing
      # it now would deny a customer an order they were charged for. Filing is
      # idempotent, so the document can follow later.
      it 'still places the order when filing the sale fails' do
        cart = ready_cart
        provider = instance_double(Spree::TaxProvider::Internal, estimate: nil)
        allow(provider).to receive(:commit).
          and_raise(Spree::Tax::ProviderUnavailable.new('could not be reached'))
        allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)
        allow_any_instance_of(Spree::Cart).to receive(:tax_provider).and_return(provider)

        result = described_class.call(cart: cart)

        expect(result).to be_success
        expect(result.value).to be_completed
      end

      it 'does not re-estimate while copying the cart onto the order' do
        provider = instance_double(Spree::TaxProvider::Internal, estimate: nil, commit: nil)
        allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)

        described_class.call(cart: ready_cart)

        # Only commit files the sale. An estimate here would be a remote call per
        # line item for an external engine, and its answer is discarded anyway.
        expect(provider).not_to have_received(:estimate)
      end

      # The copy is the source of truth: whatever the cart was taxed is what the
      # order owes. Left to itself, creating the order's line items fires
      # LineItem#update_tax_charge and writes a second row per item — the order's
      # own totals still read correctly, so the damage lands on whatever reads
      # the rows: an invoice, an e-invoicing export, a tax return.
      context 'when the cart carries tax rows' do
        let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
        let!(:rate) do
          Spree::TaxRate.create!(
            name: 'Tax Rate 1',
            store: store,
            country_code: ready_cart.tax_country&.iso,
            amount: 0.1,
            tax_category: tax_category
          )
        end

        before do
          # The line item copies its category from the variant on every save, so
          # the variant is where it has to be set.
          ready_cart.line_items.each do |line_item|
            line_item.variant.update!(tax_category: tax_category)
            line_item.reload.update!(tax_category: tax_category)
          end
          ready_cart.recalculate_totals!

          # The payment was sized before this tax existed, so the cart is
          # now a pound short and completion would stop at payment processing —
          # which reads here as "the order has no tax rows".
          ready_cart.payments.first.update!(amount: ready_cart.reload.total)
        end

        # Queried directly rather than through order.tax_lines: the association
        # is loaded during the copy and reports the cart's rows here.
        def order_rows(order)
          Spree::TaxLine.where(order_id: order.id)
        end

        it 'gives the order exactly one tax row per taxed line item' do
          expect(ready_cart.tax_lines.reload.where.not(line_item_id: nil).count).to eq(1)

          result = described_class.call(cart: ready_cart)
          # Asserted explicitly: a failed completion returns the cart, and every
          # row assertion below would then read zero for the wrong reason.
          expect(result).to be_success

          rows = order_rows(result.value).where.not(line_item_id: nil)

          expect(rows.count).to eq(1)
          expect(rows.pluck(:line_item_id).uniq.length).to eq(1)
        end

        it 'keeps the summed rows equal to the order additional tax total' do
          result = described_class.call(cart: ready_cart)
          expect(result).to be_success

          order = result.value
          expect(order_rows(order).sum(:amount)).to eq(order.additional_tax_total)
        end

        # Tax charged on a fee has to name the order's own copy of that fee.
        # Copied in the wrong order it names the cart's fee instead, which is
        # then destroyed with the cart's rows — so the charge survives on the
        # order while the tax explaining it either dangles or disappears.
        context 'when an order-level fee was taxed' do
          # A fee carries no category of its own, so it is taxed under the
          # store's default — which the surrounding context's category is not.
          before do
            default_category = Spree::TaxCategory.create!(name: 'Tax Category 2', store: store, is_default: true)
            Spree::TaxRate.create!(
              name: 'Tax Rate 2',
              store: store,
              country_code: ready_cart.tax_country&.iso,
              amount: 0.2,
              tax_category: default_category
            )
            Spree::Fee.create!(order: nil, cart: ready_cart, amount: 9, kind: 'payment', label: 'Card surcharge')
            ready_cart.reload.recalculate_totals!
            ready_cart.payments.first.update!(amount: ready_cart.reload.total)
          end

          it 'points the fee’s tax at the order’s own fee' do
            charged = ready_cart.tax_lines.reload.where.not(fee_id: nil).sum(:amount)
            expect(charged).to be > 0

            result = described_class.call(cart: ready_cart)
            expect(result).to be_success
            order = result.value

            rows = order_rows(order).where.not(fee_id: nil)
            expect(rows.sum(:amount)).to eq(charged)
            expect(rows.pluck(:fee_id).uniq).to match_array(order.fees.order_level.ids)
          end
        end
      end
    end

    describe 'business customer' do
      let(:customer) { spree_customers(:jane) }
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

      before { ready_cart.update!(customer: customer) }

      # Without this the exemption applies during checkout and vanishes from the
      # placed order, so commit and refund work from different facts.
      it 'carries the node onto the order' do
        Spree::CompanyMembership.create!(company: company, customer: customer)
        ready_cart.update!(company: company)

        order = described_class.call(cart: ready_cart).value

        expect(order.company).to eq(company)
      end

      it 'carries a node the buyer resolved to without naming it' do
        Spree::CompanyMembership.create!(company: company, customer: customer)

        order = described_class.call(cart: ready_cart.reload).value

        expect(order.company).to eq(company)
      end

      # Another request removes the buyer while the cart is being priced.
      context 'when the buyer loses the company during completion' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: customer) }
        let(:cart) { ready_cart.reload }

        before do
          allow(cart).to receive(:recalculate_totals!).and_wrap_original do |recalculate|
            membership.destroy!
            recalculate.call
          end
        end

        it 'still asks for the purchase order number the company requires' do
          company.update!(po_number_required: true)

          result = described_class.call(cart: cart)

          expect(result.error.value[:code]).to eq('validation_failed')
          expect(result.error.value[:errors].pluck(:field)).to include('po_number')
        end

        it "places the order with the company's own tax registration" do
          Spree::TaxIdentifier.create!(owner: company, kind: 'eu_vat', value: eu_vat_number(2))

          order = described_class.call(cart: cart).value

          expect(order.company).to eq(company)
          expect(order.tax_identifier.source).to eq('company')
        end
      end

      it 'leaves a consumer order with no company' do
        expect(described_class.call(cart: ready_cart).value.company).to be_nil
      end

      # A cart keeps the node it named after the membership is gone. Neither
      # that company nor the buyer's remaining one is what the sale was for,
      # so the buyer has to choose again.
      it 'refuses a buyer removed from the company the cart names' do
        membership = Spree::CompanyMembership.create!(company: company, customer: customer)
        Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 2', store: store), customer: customer)
        ready_cart.update!(company: company)
        membership.destroy!

        result = nil
        expect { result = described_class.call(cart: ready_cart.reload) }.not_to change(Spree::Order, :count)

        expect(result.error.value[:code]).to eq('validation_failed')
        expect(result.error.value[:errors].pluck(:code)).to include('company_unavailable')
      end

      # A line keeps the figure it was added at, so the company catalog's
      # price would otherwise survive the membership into the placed order.
      context 'with a line the company catalog priced' do
        let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: customer) }
        let(:line_item) { ready_cart.line_items.first }
        let!(:list_price) { line_item.price }

        before do
          # The cart's payment covers its total at the list price.
          line_item.variant.prices.find_by!(currency: ready_cart.currency, price_list_id: nil).update!(amount: list_price)
          price_list = Spree::PriceList.create!(name: 'Price List 1', store: store, status: 'active')
          Spree::Price.create!(
            variant: line_item.variant,
            currency: ready_cart.currency,
            amount: list_price - 1,
            price_list: price_list
          )
          Spree::CatalogAssignment.create!(
            catalog: Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store, price_list: price_list),
            assignable: company
          )
          line_item.update_columns(price: list_price - 1, price_list_id: price_list.id)
        end

        it 'charges the list price once the buyer is removed from the company' do
          membership.destroy!

          result = described_class.call(cart: ready_cart.reload)

          expect(result).to be_success
          expect(result.value.line_items.find_by(variant_id: line_item.variant_id).price).to eq(list_price)
        end

        it 'keeps the catalog price while the buyer still belongs to it' do
          result = described_class.call(cart: ready_cart.reload)

          expect(result).to be_success
          expect(result.value.line_items.find_by(variant_id: line_item.variant_id).price).to eq(list_price - 1)
        end

        # The buyer was charged at the price they saw, so nothing reprices it.
        it 'keeps the price a payment session settled while the prices were being confirmed' do
          membership.destroy!
          allow(Spree::Carts::PriceItems).to receive(:new).and_wrap_original do |build|
            price_items = build.call
            allow(price_items).to receive(:call).and_wrap_original do |price, **args|
              price.call(**args).tap do
                Spree::PaymentSessions::Bogus.create!(
                  payment_method: spree_payment_methods(:credit_card),
                  external_id: "bogus_#{SecureRandom.hex(3)}",
                  external_data: { 'client_secret' => "bogus_secret_#{SecureRandom.hex(3)}" },
                  status: 'pending',
                  currency: 'USD',
                  cart: ready_cart,
                  amount: ready_cart.total
                ).update_column(:status, 'completed')
              end
            end
            price_items
          end

          result = described_class.call(cart: ready_cart.reload)

          expect(result).to be_success
          expect(result.value.line_items.find_by(variant_id: line_item.variant_id).price).to eq(list_price - 1)
        end

        it 'keeps the price a settled payment session was paid at' do
          Spree::PaymentSessions::Bogus.create!(
            payment_method: spree_payment_methods(:credit_card),
            external_id: 'bogus_4',
            external_data: { 'client_secret' => 'bogus_secret_4' },
            status: 'pending',
            currency: 'USD',
            cart: ready_cart,
            amount: ready_cart.total
          ).update_column(:status, 'completed')
          membership.destroy!

          result = described_class.call(cart: ready_cart.reload)

          expect(result).to be_success
          expect(result.value.line_items.find_by(variant_id: line_item.variant_id).price).to eq(list_price - 1)
        end

        # A change landing after the quote's lines were read, but before
        # anything else looked at the table, is still for different lines.
        it 'refuses a quote for lines changed after they were read' do
          membership.destroy!
          cart = ready_cart.reload
          changed = false
          allow(cart).to receive(:resolved_company).and_wrap_original do |resolve|
            line_item.update_columns(quantity: line_item.quantity + 1) unless changed
            changed = true
            resolve.call
          end

          result = described_class.call(cart: cart)

          expect(result.error.value[:code]).to eq('cart_changed')
        end

        # The quote is taken outside the lock, so it may be for lines another
        # request has since changed.
        it 'refuses a quote for lines changed while it was asked' do
          membership.destroy!
          allow(Spree::Carts::PriceItems).to receive(:new).and_wrap_original do |build|
            build.call.tap do |service|
              allow(service).to receive(:call).and_wrap_original do |quote, **args|
                quote.call(**args).tap { line_item.update_columns(quantity: line_item.quantity + 1) }
              end
            end
          end

          result = described_class.call(cart: ready_cart.reload)

          expect(result.error.value[:code]).to eq('cart_changed')
          expect(line_item.reload.price).to eq(list_price - 1)
        end
      end
    end

    describe 'tax identifier snapshot' do
      let(:customer) { spree_customers(:jane) }
      # Distinct numbers so the assertion proves which registration won, and
      # real ones because eu_vat is format-checked.
      let(:customer_vat) { eu_vat_number(0) }
      let(:override_vat) { eu_vat_number(1) }
      let(:company_vat) { eu_vat_number(2) }

      before { ready_cart.update!(customer: customer) }

      it 'freezes the customer registration onto the order' do
        Spree::TaxIdentifier.create!(owner: customer, kind: 'eu_vat', value: customer_vat)

        order = described_class.call(cart: ready_cart).value

        snapshot = order.tax_identifier
        expect(snapshot.value).to eq(customer_vat)
        expect(snapshot.source).to eq('customer')
        expect(snapshot).to be_readonly
      end

      # A number stored before the format rule tightened, or one whose country
      # has since left the VAT area, must not turn into a failed checkout.
      it 'completes even when the stored number would no longer be accepted' do
        identifier = Spree::TaxIdentifier.create!(value: 'DE100000032', owner: customer, kind: 'eu_vat')
        identifier.update_columns(value: 'GB123456789')

        result = described_class.call(cart: ready_cart)

        expect(result).to be_success
        expect(result.value.tax_identifier.value).to eq('GB123456789')
      end

      # The evidence has to survive the certificate it came from: it lapses on
      # its own date, so re-resolving at refund time would file a credit for an
      # exempt sale as a consumer refund.
      it 'freezes the exemptions the sale was priced with onto the order' do
        claim = Spree::TaxExemption.new(reason_code: 'RESALE', reason_name: 'Resale', certificate_number: 'CERT-9',
                                        country_code: 'US', state_code: 'CA')
        allow(Spree.tax_resolve_exemptions_service).to receive(:new).
          and_return(instance_double(Spree::Tax::ResolveExemptions,
                                     call: Spree::ServiceModule::Result.new(true, [claim], nil)))

        order = described_class.call(cart: ready_cart).value

        expect(order.applied_tax_exemptions).to eq(
          [{ 'reason_code' => 'RESALE', 'reason_name' => 'Resale', 'certificate_number' => 'CERT-9',
             'country_code' => 'US', 'state_code' => 'CA', 'item_overrides' => [] }]
        )
      end

      # A draft leaves before FINALIZE, where the document is filed.
      it 'files a draft order with the tax engine' do
        draft = spree_orders(:ready_to_ship)
        draft.update_columns(status: 'draft', completed_at: nil)
        provider = instance_double(Spree::TaxProvider::Internal, commit: nil, estimate: nil)
        allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)

        expect(described_class.call(cart: draft)).to be_success
        expect(provider).to have_received(:commit).with(draft)
      end

      it 'files each order of a draft divided between sellers' do
        draft = spree_orders(:ready_to_ship_pair)
        draft.update_columns(status: 'draft', completed_at: nil, payment_status: nil)
        draft.line_items.reload.zip([spree_sellers(:northwind), spree_sellers(:lakeside)]).each do |line_item, seller|
          line_item.variant.update!(seller: seller)
          line_item.update_columns(seller_id: seller.id)
        end
        draft.reload.recalculate_totals!
        draft.payments.destroy_all
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-3',
          order: draft,
          status: 'completed',
          amount: draft.reload.total
        )
        filed = []
        provider = instance_double(Spree::TaxProvider::Internal, estimate: nil)
        allow(provider).to receive(:commit) { |placed| filed << placed }
        allow_any_instance_of(Spree::Order).to receive(:tax_provider).and_return(provider)

        result = described_class.call(cart: draft.reload)

        expect(result.value).to be_a(Spree::OrderGroup)
        expect(filed).to match_array(result.value.orders.to_a)
      end

      # An empty list, not nil: the reader has to tell "found no claim" apart
      # from an order placed before the column existed.
      it 'freezes an empty list when the sale claimed no exemption' do
        order = described_class.call(cart: ready_cart).value

        expect(order.applied_tax_exemptions).to eq([])
      end

      # Completion mints new prefixed ids, and an override that matches nothing
      # widens its claim instead of narrowing it — exempting every line.
      it 'renames a per-item carve-out onto the line the order now owns' do
        cart_line_item = ready_cart.line_items.first
        claim = Spree::TaxExemption.new(
          reason_code: 'resale',
          item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: cart_line_item.prefixed_id,
                                                                 exempt: false)]
        )
        allow(Spree.tax_resolve_exemptions_service).to receive(:new).
          and_return(instance_double(Spree::Tax::ResolveExemptions,
                                     call: Spree::ServiceModule::Result.new(true, [claim], nil)))

        order = described_class.call(cart: ready_cart).value
        order_line_item = order.line_items.first
        frozen = order.usable_exemptions.sole

        expect(order.applied_tax_exemptions.sole['item_overrides'].sole['item_id']).
          to eq(order_line_item.prefixed_id)
        expect(order_line_item.prefixed_id).not_to eq(cart_line_item.prefixed_id)
        expect(frozen.covers_item?(order_line_item)).to be(false)
      end

      # It narrowed nothing while the cart was priced either, so the order is
      # taxed the same way — and reported, since nobody can act on it.
      it 'reports a carve-out naming something the sale never had' do
        claim = Spree::TaxExemption.new(
          reason_code: 'resale',
          item_overrides: [Spree::TaxExemption::ItemOverride.new(item_id: 'li_notinthissale',
                                                                 exempt: false)]
        )
        allow(Spree.tax_resolve_exemptions_service).to receive(:new).
          and_return(instance_double(Spree::Tax::ResolveExemptions,
                                     call: Spree::ServiceModule::Result.new(true, [claim], nil)))
        allow(Rails.error).to receive(:report)

        order = described_class.call(cart: ready_cart).value

        expect(order.applied_tax_exemptions.sole['item_overrides'].sole['item_id']).
          to eq('li_notinthissale')
        expect(Rails.error).to have_received(:report).
          with(instance_of(Spree::Tax::UnusableExemptionError), hash_including(handled: true))
      end

      it 'records a checkout override as such' do
        Spree::TaxIdentifier.create!(owner: customer, kind: 'eu_vat', value: customer_vat)
        Spree::TaxIdentifier.create!(owner: ready_cart, kind: 'eu_vat', value: override_vat)

        order = described_class.call(cart: ready_cart).value

        expect(order.tax_identifier.value).to eq(override_vat)
        expect(order.tax_identifier.source).to eq('override')
      end

      it 'stamps a company registration as such' do
        company = Spree::Company.create!(name: 'Acme Corp 3', store: store)
        Spree::CompanyMembership.create!(company: company, customer: customer)
        ready_cart.update!(company: company)
        Spree::TaxIdentifier.create!(owner: company, kind: 'eu_vat', value: company_vat)

        order = described_class.call(cart: ready_cart).value

        expect(order.tax_identifier.value).to eq(company_vat)
        expect(order.tax_identifier.source).to eq('company')
        # The copy belongs to the order, not the company it was resolved from.
        expect(order.tax_identifier.owner).to eq(order)
      end

      it 'copies nothing for a consumer sale' do
        order = described_class.call(cart: ready_cart).value

        expect(order.tax_identifier).to be_nil
      end
    end

    describe 'cart metadata' do
      it 'carries the cart metadata onto the order' do
        ready_cart.update!(metadata: { 'gift_message' => 'Happy birthday', 'delivery' => { 'window' => 'am' } })

        order = described_class.call(cart: ready_cart).value

        expect(order.reload.metadata).to eq('gift_message' => 'Happy birthday', 'delivery' => { 'window' => 'am' })
      end

      it 'gives the order its own copy rather than sharing the cart hash' do
        ready_cart.update!(metadata: { 'delivery' => { 'window' => 'am' } })

        order = described_class.call(cart: ready_cart).value
        order.metadata['delivery']['window'] = 'pm'

        expect(ready_cart.metadata['delivery']['window']).to eq('am')
      end

      it 'leaves the order metadata empty when the cart has none' do
        order = described_class.call(cart: ready_cart).value

        expect(order.reload.metadata).to eq({})
      end
    end

    describe 'cart custom fields' do
      it 'carries what the shopper filled in onto the order' do
        definition = Spree::CustomFieldDefinition.create!(
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: 'Spree::Order',
          label: 'Order Notes',
          store: ready_cart.store,
          namespace: 'checkout',
          key: 'gift_message',
          storefront_writable: true
        )
        ready_cart.set_custom_field(definition, 'Happy birthday')

        order = described_class.call(cart: ready_cart).value

        expect(order.reload.get_custom_field('checkout.gift_message').value).to eq('Happy birthday')
      end

      it "carries what the shopper wrote on each line onto the order's copy of it" do
        definition = Spree::CustomFieldDefinition.create!(
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          resource_type: 'Spree::LineItem',
          key: 'engraving',
          label: 'Engraving',
          storefront_writable: true,
          store: ready_cart.store,
          namespace: 'custom'
        )
        ready_cart.line_items.first.set_custom_field(definition, 'Anna')

        order = described_class.call(cart: ready_cart).value

        expect(order.reload.line_items.first.get_custom_field('custom.engraving').value).to eq('Anna')
        expect(ready_cart.line_items.first.custom_fields.count).to eq(1)
      end
    end

    describe 'the agent behind the cart' do
      it 'carries it onto the order' do
        handed_off_at = 1.hour.ago.change(usec: 0)
        Spree::Cart.where(id: ready_cart.id).update_all(
          agent_user_agent: 'ExampleAgent/1.0', agent_profile_url: 'https://agent.example.com/profile',
          agent_verified: true, agent_handed_off_at: handed_off_at
        )
        ready_cart.reload

        order = described_class.call(cart: ready_cart).value

        expect(order).to have_attributes(agent_user_agent: 'ExampleAgent/1.0', agent_profile_url: 'https://agent.example.com/profile',
                                         agent_verified: true, agent_handed_off_at: handed_off_at, agent_name: 'agent.example.com')
      end
    end

    describe 'the buyer purchase order' do
      it 'carries the reference onto the order' do
        ready_cart.update!(po_number: 'PO-4471')

        order = described_class.call(cart: ready_cart).value

        expect(order.po_number).to eq('PO-4471')
      end

      it 'leaves the reference empty when the buyer gave none' do
        order = described_class.call(cart: ready_cart).value

        expect(order.po_number).to be_nil
      end

      # The same blob, not a second upload — and the cart keeps its own copy so
      # a rolled-back completion leaves the buyer's file where they left it.
      it 'attaches the same document to the order' do
        ready_cart.po_document.attach(
          io: StringIO.new('%PDF-1.4 purchase order'),
          filename: 'po.pdf',
          content_type: 'application/pdf'
        )

        order = described_class.call(cart: ready_cart).value

        expect(order.po_document).to be_attached
        expect(order.po_document.blob_id).to eq(ready_cart.reload.po_document.blob_id)
        expect(order.po_document.filename.to_s).to eq('po.pdf')
      end

      it 'attaches nothing when the buyer uploaded nothing' do
        order = described_class.call(cart: ready_cart).value

        expect(order.po_document).not_to be_attached
      end

      # The order is persisted and unchanged by the time the copy runs, so
      # `attach` saves immediately and answers nil rather than raising when the
      # save is refused. Unchecked, the buyer's paperwork would vanish at
      # placement with nothing reported.
      it 'fails the completion rather than silently placing the order without the document' do
        ready_cart.po_document.attach(
          io: StringIO.new('%PDF-1.4 purchase order'),
          filename: 'po.pdf',
          content_type: 'application/pdf'
        )
        allow_any_instance_of(ActiveStorage::Attached::One).to receive(:attach).and_return(nil)

        expect { described_class.call(cart: ready_cart) }.to raise_error(ActiveRecord::RecordInvalid)
      end
    end

    describe 'cart copiers' do
      let(:received) { [] }
      let(:copier) { ->(**args) { received << args } }

      before { allow(Spree).to receive(:cart_copiers).and_return([copier]) }

      it 'hands each copier the cart, the order and every cart line paired with its copy' do
        order = described_class.call(cart: ready_cart).value

        expect(received.size).to eq(1)
        expect(received.first[:cart]).to eq(ready_cart)
        expect(received.first[:order]).to eq(order)

        line_item_map = received.first[:line_item_map]
        expect(line_item_map.keys).to match_array(ready_cart.line_items.to_a)
        expect(line_item_map.values.map(&:id)).to match_array(order.line_items.ids)
      end

      # The copy runs in the same transaction as the order, so a copier that
      # cannot finish leaves the cart as it was rather than an order missing
      # what the extension kept against it.
      it 'rolls the completion back when a copier raises' do
        allow(Spree).to receive(:cart_copiers).and_return([->(**) { raise ActiveRecord::RecordInvalid, Spree::Order.new }])

        expect { described_class.call(cart: ready_cart) }.to raise_error(ActiveRecord::RecordInvalid)
        expect(Spree::Order.where(cart_id: ready_cart.id)).to be_empty
        expect(ready_cart.reload.completing_at).to be_nil
      end
    end

    describe 'guest checkout policy' do
      it 'fails when the channel forbids guest checkout and the cart has no customer' do
        allow_any_instance_of(Spree::Cart).to receive(:guest_checkout_disallowed?).and_return(true)

        result = described_class.call(cart: ready_cart)
        expect(result).to be_failure
        expect(ready_cart.reload.completed_at).to be_nil
      end
    end

    describe 'stock reservations' do
      it 'releases reservations on successful completion' do
        line_item = ready_cart.line_items.first
        stock_level = line_item.variant.stock_levels.first
        Spree::StockReservation.create!(cart: ready_cart, order: nil, line_item: line_item, stock_level: stock_level, quantity: 1, expires_at: 1.hour.from_now)

        expect { described_class.call(cart: ready_cart) }.to change { Spree::StockReservation.count }.by(-1)
      end

      context 'when the cart holds all remaining stock' do
        let(:line_item) { ready_cart.line_items.first }
        let(:stock_level) { line_item.variant.stock_levels.first }

        before do
          stub_store_preferences(stock_reservations_enabled: true)
          line_item.variant.stock_levels.each do |level|
            level.update!(backorderable: false)
            level.set_count_on_hand(0)
          end
          stock_level.set_count_on_hand(line_item.quantity)
          Spree::StockReservation.create!(cart: ready_cart, line_item: line_item, stock_level: stock_level,
                                          quantity: line_item.quantity, expires_at: 10.minutes.from_now)
        end

        it 'places the reserved units without treating its own hold as unavailable stock' do
          expect(stock_level.reload.purchasable_count).to eq(0)

          result = described_class.call(cart: ready_cart)

          expect(result).to be_success
          expect(result.value).to be_placed
          expect(stock_level.reload.allocated_count).to eq(line_item.quantity)
          expect(stock_level.reserved_count).to eq(0)
        end

        it 'keeps another checkout\'s hold while placing its own units' do
          stock_level.set_count_on_hand(line_item.quantity + 1)
          other_cart = spree_carts(:empty)
          other_line = Spree::LineItem.create!(quantity: 1, price: 10, cart: other_cart, order: nil, variant: line_item.variant)
          other_hold = Spree::StockReservation.create!(cart: other_cart, line_item: other_line, stock_level: stock_level,
                                                       quantity: 1, expires_at: 10.minutes.from_now)

          result = described_class.call(cart: ready_cart)

          expect(result).to be_success
          expect(other_hold.reload.cart_id).to eq(other_cart.id)
          expect(other_hold.order_id).to be_nil
          expect(stock_level.reload.reserved_count).to eq(1)
          expect(stock_level.allocated_count).to eq(line_item.quantity)
        end

        it 'returns the hold to the cart when a later copier fails' do
          hold = ready_cart.stock_reservations.sole
          allow(Spree).to receive(:cart_copiers).and_return([->(**) { raise 'cart copier failed' }])

          expect { described_class.call(cart: ready_cart) }.to raise_error(RuntimeError, 'cart copier failed')

          expect(Spree::Order.where(cart_id: ready_cart.id)).to be_empty
          expect(hold.reload.cart_id).to eq(ready_cart.id)
          expect(hold.order_id).to be_nil
          expect(stock_level.reload.reserved_count).to eq(line_item.quantity)
          expect(stock_level.allocated_count).to eq(0)
        end

        it 'restores the original cart line and held stock after payment fails' do
          hold = ready_cart.stock_reservations.sole
          allow(Spree::Payments::Process).to receive(:call).and_return(double(failure?: false))

          result = described_class.call(cart: ready_cart)

          expect(result).to be_failure
          expect(result.error.value[:code]).to eq('payment_failed')
          expect(Spree::Order.where(cart_id: ready_cart.id)).to be_empty
          expect(hold.reload.cart_id).to eq(ready_cart.id)
          expect(hold.order_id).to be_nil
          expect(hold.line_item_id).to eq(line_item.id)
          expect(stock_level.reload.reserved_count).to eq(line_item.quantity)
          expect(stock_level.allocated_count).to eq(0)
          expect(ready_cart.reload.completing_at).to be_nil
          expect(ready_cart.completed_at).to be_nil
        end
      end

      context 'when reserved lines belong to different sellers' do
        let(:ready_cart) { two_line_cart }

        it 'keeps each sibling held until its own order is placed' do
          stub_store_preferences(stock_reservations_enabled: true)
          sellers = [spree_sellers(:northwind), spree_sellers(:lakeside)]
          ready_cart.line_items.reload.zip(sellers).each do |line_item, seller|
            line_item.variant.update!(seller: seller)
            line_item.update_columns(seller_id: seller.id)
            line_item.variant.stock_levels.each do |level|
              level.update!(backorderable: false)
              level.set_count_on_hand(0)
            end
            level = line_item.variant.stock_levels.first
            level.set_count_on_hand(line_item.quantity)
            Spree::StockReservation.create!(cart: ready_cart, line_item: line_item, stock_level: level,
                                            quantity: line_item.quantity, expires_at: 10.minutes.from_now)
          end
          protected_siblings = []
          observe_siblings = lambda do |group|
            group.orders.where(status: 'draft').find_each do |sibling|
              protected_siblings << sibling.id
              expect(sibling.stock_reservations.pluck(:line_item_id)).to match_array(sibling.line_items.ids)
              sibling.line_items.each do |line|
                level = line.variant.stock_levels.first
                expect(level.reload.reserved_count).to eq(line.quantity)
                expect(level.allocated_count).to eq(0)
                expect(level.purchasable_count).to eq(0)
              end
            end
          end
          completion = Class.new(Spree::Orders::Complete) do
            workflow_key 'orders.complete'

            define_method(:complete_sibling_orders) do
              observe_siblings.call(order_group) if order_group
              super()
            end
            private :complete_sibling_orders
          end
          allow(Spree).to receive(:order_complete_workflow).and_return(completion)

          result = described_class.call(cart: ready_cart)

          expect(result).to be_success
          expect(result.value).to be_a(Spree::OrderGroup)
          expect(result.value.orders).to all(be_placed)
          expect(protected_siblings.size).to eq(1)
          expect(ready_cart.reload.stock_reservations).to be_empty
        end
      end
    end

    describe 'admin/B2B order path' do
      let(:order) { spree_orders(:draft) }

      it 'finalizes a draft order through the same service' do
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          source: spree_credit_cards(:ready_to_ship),
          response_code: 'BGS-4',
          order: order,
          amount: order.total,
          status: 'pending'
        )

        result = described_class.call(cart: order)
        expect(result).to be_success
        expect(order.reload.completed_at).to be_present
      end

      it 'refuses a canceled draft order' do
        order.update_columns(status: 'canceled', canceled_at: Time.current)

        result = described_class.call(cart: order)
        expect(result).to be_failure
        expect(order.reload.completed_at).to be_nil
      end
    end

    describe 'payment failure compensation' do
      it 'rolls the draft order back and re-points money records to the cart' do
        # A payment that never completes: processing is a no-op, so coverage
        # stays below total and the pre-capture rollback arm fires.
        allow(Spree::Payments::Process).to receive(:call).and_return(double(failure?: false))
        payment = ready_cart.payments.first

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('payment_failed')
        expect(Spree::Order.where(cart_id: ready_cart.id)).to be_none
        expect(payment.reload.cart_id).to eq(ready_cart.id)
        expect(payment.order_id).to be_nil
        expect(ready_cart.reload.completing_at).to be_nil
        expect(ready_cart.completed_at).to be_nil
      end
    end

    describe 'net-terms completion (payment_pending)' do
      let(:uncovered_cart) { spree_carts(:ready_for_delivery) }

      it 'does not waive the payment requirement on carts — net terms is a draft-order flow' do
        result = described_class.call(cart: uncovered_cart, payment_pending: true)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('validation_failed')
        expect(result.error.value[:errors].map { |error| error[:code] }).to include('payment_required')
      end

      it 'completes without capturing when the payment is authorized but pending' do
        uncovered_cart.payments.create!(payment_method: Spree::PaymentMethod.first, amount: uncovered_cart.total, status: 'pending')

        result = described_class.call(cart: uncovered_cart, payment_pending: true)

        expect(result).to be_success
        expect(result.value.status).to eq('placed')
        expect(result.value.payment_total).to eq(0)
      end
    end

    describe 'crash-window replay' do
      it 'returns the whole seller group when a retained draft divides during replay' do
        cart = two_line_cart
        cart.line_items.zip([spree_sellers(:northwind), spree_sellers(:lakeside)]).each do |line, seller|
          line.variant.update!(seller: seller)
          line.update_columns(seller_id: seller.id)
        end
        interrupted = Class.new(described_class) do
          workflow_key 'carts.complete'

          private

          def finalize_completion
            failure(cart, code: 'completion_failed')
          end
        end
        expect(interrupted.call(cart: cart)).to be_failure
        draft = Spree::Order.find_by!(cart_id: cart.id)
        payment_ids = draft.payments.ids

        result = described_class.call(cart: cart.reload)

        expect(result).to be_success
        expect(result.value).to be_a(Spree::OrderGroup)
        expect(result.value.orders).to all(be_placed)
        expect(result.value.orders.count).to eq(2)
        expect(result.value.payments.ids).to match_array(payment_ids)
        expect(described_class.call(cart: cart.reload).value.id).to eq(result.value.id)
      end

      it 'heals a completion that died between the order commit and the cart stamp' do
        order = described_class.call(cart: ready_cart).value
        # Simulate the crash window: order placed, cart stamp lost
        # (update_all — the readonly completed-cart guard blocks AR writes).
        Spree::Cart.where(id: ready_cart.id).update_all(completed_at: nil, completing_at: Time.current)
        crashed_cart = Spree::Cart.find(ready_cart.id)

        result = described_class.call(cart: crashed_cart)

        expect(result).to be_success
        expect(result.value.id).to eq(order.id)
        expect(crashed_cart.reload.completed_at).to be_present
        expect(crashed_cart.completing_at).to be_nil
        expect(Spree::Order.where(cart_id: crashed_cart.id).count).to eq(1)
      end

      it 'returns a canceled order from a previous completion without re-finalizing' do
        order = described_class.call(cart: ready_cart).value
        order.update_columns(status: 'canceled', canceled_at: Time.current)

        result = described_class.call(cart: ready_cart.reload)

        expect(result).to be_success
        expect(result.value.status).to eq('canceled')
      end
    end

    describe 'before_finalize hook' do
      after { Spree.hooks.clear! }

      it 'dispatches with the workflow instance before the order places' do
        seen = nil
        Spree.hooks.register('carts.complete.before_finalize') do |flow|
          seen = { order_placed: flow.order.placed?, cart_id: flow.cart.id }
        end

        described_class.call(cart: ready_cart)

        expect(seen).to eq(order_placed: false, cart_id: ready_cart.id)
      end
    end

    describe 'coupon codes' do
      # Two off each item, for whoever holds its one code.
      def multi_code_promotion
        promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, kind: :coupon_code, store: store, multi_codes: true,
                                             number_of_codes: 1)
        Spree::Promotion::Actions::CreateItemAdjustments.create!(promotion: promotion,
                                                                 calculator: Spree::Calculator::FlatRate.new(preferred_amount: 2))
        promotion
      end

      it 're-points an applied cart coupon code to the order and marks it used' do
        promotion = multi_code_promotion
        coupon_code = promotion.coupon_codes.first
        coupon_code.update!(cart: ready_cart)
        ready_cart.update_columns(coupon_code: coupon_code.code)

        result = described_class.call(cart: ready_cart)

        expect(result).to be_success
        expect(coupon_code.reload.state).to eq('used')
        expect(coupon_code.order_id).to eq(result.value.id)
        expect(coupon_code.cart_id).to be_nil
      end

      it 'detaches codes whose promotion did not apply' do
        promotion = Spree::Promotion.create!(
          name: 'Promo',
          code: 'CODE-1',
          starts_at: 1.hour.ago,
          kind: :coupon_code,
          store: store
        )
        coupon_code = Spree::CouponCode.create!(code: 'PROMO1', promotion: promotion, cart: ready_cart)

        result = described_class.call(cart: ready_cart)

        expect(result).to be_success
        expect(coupon_code.reload.state).to eq('unused')
        expect(coupon_code.order_id).to be_nil
      end

      it 'refuses a cart discounted by a code another cart has since taken' do
        promotion = multi_code_promotion
        coupon_code = promotion.coupon_codes.first
        coupon_code.update!(cart: ready_cart)
        ready_cart.update_columns(coupon_code: coupon_code.code)
        ready_cart.recalculate_totals!
        coupon_code.update!(cart: spree_carts(:empty))

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('coupon_code_unavailable')
        expect(ready_cart.reload.order).to be_nil
        expect(ready_cart.discounts.where(promotion_id: promotion.id)).to be_present
      end

      it 'refuses a cart showing a code it gave up, rather than naming it on the order' do
        promotion = multi_code_promotion
        ready_cart.update_columns(coupon_code: promotion.coupon_codes.first.code)

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('coupon_code_unavailable')
        expect(ready_cart.reload.order).to be_nil
      end
    end

    describe 'limited promotions' do
      let(:customer) { spree_customers(:jane) }
      let(:promotion) { order_promotion(kind: :automatic, usage_limit: 5) }

      def order_promotion(amount: 10, **attributes)
        promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, store: store, **attributes)
        Spree::Promotion::Actions::CreateAdjustment.create!(promotion: promotion,
                                                            calculator: Spree::Calculator::FlatRate.new(preferred_amount: amount))
        promotion
      end

      def discounted_by_promotion(purchase)
        purchase.discounts.where(promotion_id: promotion.id)
      end

      before do
        ready_cart.update_columns(customer_id: customer.id)
        promotion.activate(order: ready_cart)
        ready_cart.recalculate_totals!
      end

      it 'locks the promotion before counting its redemptions' do
        expect(discounted_by_promotion(ready_cart)).to be_present
        expect(Spree::Promotion).to receive(:lock_redemptions_for).with(ready_cart).at_least(:once).and_call_original

        result = described_class.call(cart: ready_cart)

        expect(result).to be_success
        expect(discounted_by_promotion(result.value)).to be_present
      end

      context 'when it allows one redemption per customer' do
        let(:promotion) do
          order_promotion(kind: :automatic).tap do |promotion|
            promotion.rules << Spree::Promotion::Rules::OneUsePerUser.new
          end
        end

        it 'leaves it off a second checkout the customer is completing at the same time' do
          expect(discounted_by_promotion(ready_cart)).to be_present

          other_checkout = spree_orders(:draft).tap { |order| order.update!(customer: customer) }
          promotion.activate(order: other_checkout)
          other_checkout.recalculate_totals!
          other_checkout.update_columns(cart_id: spree_carts(:empty).id, status: 'draft', completed_at: nil)
          expect(discounted_by_promotion(other_checkout)).to be_present

          result = described_class.call(cart: ready_cart)

          expect(result).to be_success
          expect(discounted_by_promotion(result.value)).to be_empty
        end
      end

      # A cart can hold several codes, of which only the best discounts it.
      # When that one has run out the next takes over inside the lock, so it
      # has to be locked before its redemptions are counted too.
      context 'when the cart holds limited codes besides the one discounting it' do
        let(:promotion) { limited_code(3) }
        let(:second_promotion) { limited_code(2) }
        let(:third_promotion) { limited_code(1) }

        def limited_code(amount)
          order_promotion(kind: :coupon_code, code: "SAVE#{amount}", usage_limit: 1, amount: amount)
        end

        def redeem_elsewhere(limited_promotion, other_order)
          limited_promotion.activate(order: other_order)
          other_order.recalculate_totals!
          other_order.update_columns(status: 'placed', completed_at: Time.current)
        end

        before do
          [second_promotion, third_promotion].each { |held| held.activate(order: ready_cart) }
          ready_cart.recalculate_totals!
        end

        it 'locks them all before counting, and the best one left discounts the order' do
          expect(ready_cart.discounts.promotion.pluck(:promotion_id).uniq).to eq([promotion.id])

          locked_first = nil
          allow(Spree::Promotion).to receive(:lock_redemptions_for).and_wrap_original do |original, purchase|
            original.call(purchase).tap do |ids|
              next if locked_first

              locked_first = ids
              # Checkouts that committed while this one waited for the rows.
              redeem_elsewhere(promotion, spree_orders(:draft))
              redeem_elsewhere(second_promotion, spree_orders(:other_draft))
            end
          end

          result = described_class.call(cart: ready_cart)

          expect(locked_first).to eq([promotion.id, second_promotion.id, third_promotion.id])
          expect(result).to be_success
          expect(result.value.discounts.promotion.pluck(:promotion_id).uniq).to eq([third_promotion.id])
        end
      end
    end

    describe 'a delivery method changed after the delivery options were quoted' do
      let(:chosen_method) { ready_cart.fulfillments.first.selected_delivery_rate.delivery_method }

      before do
        ready_cart
        Spree::DeliveryMethod.create!(
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          store: store,
          name: 'Express'
        ).calculator.update!(preferred_amount: 25, preferred_currency: 'USD')
        Spree::DeliveryMethod.update_all(updated_at: 2.hours.ago)
        Spree::DeliveryRate.where(fulfillment: ready_cart.fulfillments).update_all(created_at: 1.hour.ago)
      end

      it 'completes at the chosen delivery when it is still offered as it was' do
        chosen_method.update!(tracking_url: 'https://tracking.example.com/:tracking')

        result = described_class.call(cart: ready_cart)

        expect(result).to be_success
        expect(result.value.fulfillments.first.delivery_method).to eq(chosen_method)
      end

      it 'refuses the cart when its chosen delivery was hidden, and leaves it for the next read to quote again' do
        chosen_method.update!(storefront_visible: false)

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('cart_changed')
        expect(ready_cart.reload.order).to be_nil
        expect(ready_cart).to be_delivery_rates_stale
      end

      it 'refuses the sale, rather than raising, when the tax engine cannot price the new quote' do
        chosen_method.update!(storefront_visible: false)
        allow(ready_cart).to receive(:recalculate_totals!).
          and_raise(Spree::Tax::ProviderUnavailable.new('could not be reached', provider_key: 'probe'))

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('tax_provider_unavailable')
      end

      it 'refuses the cart when its chosen carrier service changed at the same price' do
        rate = ready_cart.fulfillments.first.selected_delivery_rate
        rate.update_columns(carrier: 'UPS', service_level: 'Ground')
        chosen_method.update!(tracking_url: 'https://tracking.example.com/:tracking')

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('cart_changed')
      end

      it 'refuses the cart when its chosen delivery was repriced' do
        chosen_method.calculator.update!(preferred_amount: 30)

        result = described_class.call(cart: ready_cart)

        expect(result).to be_failure
        expect(result.error.value[:code]).to eq('cart_changed')
      end
    end
  end
end
