require 'spec_helper'

RSpec.describe 'Spree::Returns workflows' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:shipped_pair) }
  let(:fulfillment_items) { order.fulfillment_items.to_a }

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  def create_return(items: nil, **overrides)
    Spree::Returns::Create.call(
      order: order,
      items: items || [{ fulfillment_item: fulfillment_items.first, quantity: 1 }],
      **overrides
    )
  end

  # A return of the order's first item, past the steps before the one under test.
  def return_of(order, received_quantity: 0, **attributes)
    returned = order.fulfillment_items.first
    Spree::Return.create!(
      store: store,
      order: order,
      stock_location: spree_stock_locations(:warehouse),
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: returned,
        line_item: returned.line_item,
        variant: returned.variant,
        quantity: 1,
        received_quantity: received_quantity
      )],
      **attributes
    )
  end

  def approved_return_of(order)
    return_of(order, status: 'approved', approved_at: Time.current)
  end

  def received_return_of(order)
    return_of(order, status: 'received', approved_at: 1.day.ago, received_at: Time.current, received_quantity: 1)
  end

  describe Spree::Returns::Create do
    it 'opens a requested return with line items' do
      result = create_return

      expect(result).to be_success
      expect(result.value).to be_requested
      expect(result.value.return_line_items.count).to eq(1)
    end

    it 'defaults the stock location to where the goods shipped from' do
      expect(create_return.value.stock_location).to eq(order.shipments.first.stock_location)
    end

    # A merchant who inspects and restocks returns at one processing centre
    # turns the flag off everywhere else, and goods stop coming back to the
    # warehouse that shipped them.
    context 'when the shipping location does not accept returns' do
      let!(:returns_centre) do
        create_stock_location(
          store: store,
          name: "Returns centre #{SecureRandom.hex(3)}",
          returns_enabled: true,
          default: false
        )
      end

      before { spree_stock_locations(:warehouse, :shop).each { |location| location.update!(returns_enabled: false) } }

      it 'sends them to a location that does' do
        expect(create_return.value.stock_location).to eq(returns_centre)
      end

      # A store's locations include every seller's own warehouses, and an
      # operator's goods must never be routed into one.
      it 'never routes first-party goods into a seller warehouse' do
        seller_location = create_stock_location(
          store: store,
          name: "Seller depot #{SecureRandom.hex(3)}",
          seller: Spree::Seller.create!(name: 'Seller 1', store: store),
          returns_enabled: true,
          default: true
        )

        result = create_return
        expect(result).to be_success, result.error.to_s
        expect(result.value.stock_location).not_to eq(seller_location)
        expect(result.value.stock_location).to eq(returns_centre)
      end

      # Somewhere has to take the parcel, even on a store that has turned
      # every flag off.
      it 'falls back to where they shipped from when nowhere accepts returns' do
        returns_centre.update!(returns_enabled: false)

        expect(create_return.value.stock_location).to eq(order.shipments.first.stock_location)
      end
    end

    it 'refuses an order that was never completed' do
      cart_order = spree_orders(:empty)

      result = Spree::Returns::Create.call(order: cart_order, items: [])

      expect(result).to be_failure
    end

    it 'refuses to return more than was fulfilled' do
      result = create_return(items: [{ fulfillment_item: fulfillment_items.first, quantity: 99 }])

      expect(result).to be_failure
      expect(result.error.value).to include('can be returned')
    end

    # A customer can only send back what reached them. Staff may still open
    # a return on goods in the warehouse.
    context 'when the fulfillment has not shipped' do
      let(:order) { spree_orders(:ready_to_ship) }

      it 'refuses a customer return' do
        result = create_return

        expect(result).to be_failure
        expect(result.error.value).to include('has not shipped yet')
        expect(order.reload.returns).to be_empty
      end

      it 'lets staff open one' do
        expect(create_return(created_by: spree_admin_users(:admin))).to be_success
      end
    end

    # Units already covered by an open return must not come back twice.
    it 'counts quantities already requested on another return' do
      create_return

      result = create_return

      expect(result).to be_failure
    end

    it 'lets a validate handler enforce a return window' do
      Spree.hooks.register('returns.create.validate') do |workflow|
        workflow.reject!('outside the return window') if workflow.order.completed_at < 30.days.ago
      end
      order.update_columns(completed_at: 60.days.ago)

      result = create_return

      expect(result).to be_failure
      expect(result.error.to_s).to eq('outside the return window')
      expect(order.reload.returns).to be_empty
    end
  end

  describe Spree::Returns::Approve do
    it 'moves a requested return to approved' do
      return_record = create_return.value

      result = Spree::Returns::Approve.call(return_record: return_record)

      expect(result).to be_success
      expect(result.value).to be_approved
      expect(result.value.approved_at).to be_present
    end

    it 'refuses anything not currently requested' do
      return_record = approved_return_of(spree_orders(:shipped))

      expect(Spree::Returns::Approve.call(return_record: return_record)).to be_failure
    end
  end

  describe Spree::Returns::Receive do
    let(:return_record) { approved_return_of(spree_orders(:shipped)) }
    let(:line) { return_record.return_line_items.first }

    it 'receives everything as requested by default' do
      result = Spree::Returns::Receive.call(return_record: return_record)

      expect(result).to be_success
      expect(result.value).to be_received
      expect(line.reload.received_quantity).to eq(line.quantity)
    end

    it 'restocks resellable goods' do
      variant = line.variant
      stock_level = return_record.stock_location.stock_level_or_create(variant)

      expect { Spree::Returns::Receive.call(return_record: return_record) }.
        to change { stock_level.reload.count_on_hand }.by(line.quantity)
    end

    it 'records the restock as a confirmed change to the order' do
      Spree::Returns::Receive.call(return_record: return_record)

      order_change = return_record.order_changes.sole
      expect(order_change).to be_confirmed
      expect(order_change.actions.map(&:kind)).to eq(['receive_item'])
      expect(order_change.actions.first.quantity).to eq(line.quantity)
    end

    # The restock rides an order change, and an order has one open at a time.
    it 'refuses while another change to the order is open' do
      Spree::OrderChanges::Begin.call(order: return_record.order)

      result = Spree::Returns::Receive.call(return_record: return_record)

      expect(result).to be_failure
      expect(result.error.value).to eq(:order_change_in_progress)
      expect(return_record.reload).to be_approved
    end

    # The whole reason receiving is a workflow and not a state transition.
    it 'records a partial, non-resellable receipt without restocking' do
      variant = line.variant
      stock_level = return_record.stock_location.stock_level_or_create(variant)

      result = Spree::Returns::Receive.call(
        return_record: return_record,
        items: [{ return_line_item: line, quantity: 1, resellable: false }]
      )

      expect(result).to be_success
      expect(line.reload.received_quantity).to eq(1)
      expect(line.resellable).to be(false)
      expect(stock_level.reload.count_on_hand).to eq(stock_level.count_on_hand)
    end

    it 'refuses to receive more than was requested' do
      result = Spree::Returns::Receive.call(
        return_record: return_record,
        items: [{ return_line_item: line, quantity: line.quantity + 5 }]
      )

      expect(result).to be_failure
    end

    context 'when a line comes back in parts' do
      let(:stock_level) { return_record.stock_location.stock_level_or_create(line.variant) }

      before { line.update!(quantity: 3, pre_tax_amount: 75) }

      it 'records part of a line as resellable and the rest as not, restocking only the resellable part' do
        expect do
          result = Spree::Returns::Receive.call(
            return_record: return_record,
            items: [
              { return_line_item: line, quantity: 2, resellable: true },
              { return_line_item: line, quantity: 1, resellable: false }
            ]
          )
          expect(result).to be_success
        end.to change { stock_level.reload.count_on_hand }.by(2).
          and change { Spree::StockMovement.where(stock_level: stock_level).count }.by(1)

        line.reload
        expect(line.received_quantity).to eq(3)
        expect(line.resellable_quantity).to eq(2)
        expect(line.resellable).to be(false)
        expect(return_record.reload.refund_total).to eq(75)
      end

      it 'receives the rest of a partly received return later' do
        Spree::Returns::Receive.call(return_record: return_record, items: [{ return_line_item: line, quantity: 1 }])
        on_hand_after_first = stock_level.reload.count_on_hand

        result = Spree::Returns::Receive.call(
          return_record: return_record.reload,
          items: [{ return_line_item: line, quantity: 2, resellable: false }]
        )

        expect(result).to be_success
        expect(result.value).to be_received
        line.reload
        expect(line.received_quantity).to eq(3)
        expect(line.resellable_quantity).to eq(1)
        expect(return_record.reload.refund_total).to eq(75)
        expect(stock_level.reload.count_on_hand).to eq(on_hand_after_first)
      end

      it 'receives only what is still outstanding when no items are named' do
        Spree::Returns::Receive.call(return_record: return_record, items: [{ return_line_item: line, quantity: 1 }])

        expect { Spree::Returns::Receive.call(return_record: return_record.reload) }.
          to change { stock_level.reload.count_on_hand }.by(2)
        expect(line.reload.received_quantity).to eq(3)
      end

      it 'refuses to receive more than is still outstanding' do
        Spree::Returns::Receive.call(return_record: return_record, items: [{ return_line_item: line, quantity: 2 }])

        result = Spree::Returns::Receive.call(
          return_record: return_record.reload,
          items: [{ return_line_item: line, quantity: 1 }, { return_line_item: line, quantity: 1, resellable: false }]
        )

        expect(result).to be_failure
        expect(line.reload.received_quantity).to eq(2)
      end

      it 'refuses a return whose every unit has been received' do
        Spree::Returns::Receive.call(return_record: return_record)

        expect(Spree::Returns::Receive.call(return_record: return_record.reload)).to be_failure
      end
    end

    it 'refuses a return that has not been approved' do
      requested = return_of(spree_orders(:other_shipped))

      expect(Spree::Returns::Receive.call(return_record: requested)).to be_failure
    end
  end

  describe Spree::Returns::Refund do
    let(:return_record) { received_return_of(spree_orders(:shipped)) }

    it 'refuses a return that has not been received' do
      approved = approved_return_of(spree_orders(:other_shipped))

      expect(Spree::Returns::Refund.call(return_record: approved)).to be_failure
    end

    it 'refuses an unknown refund method' do
      result = Spree::Returns::Refund.call(return_record: return_record, refund_method: 'crypto')

      expect(result).to be_failure
      expect(result.error.value[:base].join).to include('original_payment')
    end

    it 'refuses more than the return is owed' do
      result = Spree::Returns::Refund.call(return_record: return_record, amount: 10_000)

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_exceeds_balance)
    end

    it 'refuses zero while the customer is still owed money' do
      result = Spree::Returns::Refund.call(return_record: return_record, amount: 0)

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_amount_required)
      expect(return_record.reload).to be_received
    end

    it 'refuses a negative amount' do
      result = Spree::Returns::Refund.call(return_record: return_record, amount: -1)

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_amount_negative)
    end

    # A free gift sent back is owed nothing, and refusing to refund it left the
    # return received for good, with no step that could close it.
    context 'when nothing is owed' do
      before do
        return_record.return_line_items.each { |line| line.update!(pre_tax_amount: 0) }
        return_record.reload
      end

      %w[original_payment store_credit].each do |refund_method|
        it "closes the return without moving any money when asked for #{refund_method}", :events do
          allow(Spree::Events).to receive(:publish)
          order = return_record.order
          provider = instance_double(Spree::TaxProvider::Internal, refund: nil, estimate: nil, estimate_refund: nil)
          allow(order).to receive(:tax_provider).and_return(provider)
          allow_any_instance_of(Spree::Return).to receive(:order).and_return(order)

          result = Spree::Returns::Refund.call(return_record: return_record, refund_method: refund_method)

          expect(result).to be_success
          expect(result.value).to be_refunded
          expect(return_record.refunds).to be_empty
          expect(Spree::StoreCredit.where(originator: return_record)).to be_empty
          expect(provider).not_to have_received(:refund)
          expect(Spree::Events).to have_received(:publish).with('return.refunded', any_args)
        end
      end
    end

    # Completing a return whose money already went back moves nothing, so there
    # is no tax to credit a second time.
    it 'credits no tax when the money already went back' do
      create_store_credit(
        customer: spree_customers(:jane),
        originator: return_record,
        amount: return_record.refund_total
      )
      order = return_record.order
      provider = instance_double(Spree::TaxProvider::Internal, refund: nil, estimate: nil, estimate_refund: nil)
      allow(order).to receive(:tax_provider).and_return(provider)
      allow_any_instance_of(Spree::Return).to receive(:order).and_return(order)

      result = Spree::Returns::Refund.call(return_record: return_record)

      expect(result.value).to be_refunded
      expect(provider).not_to have_received(:refund)
    end

    context 'to store credit' do
      it 'issues credit inside the transaction and marks the return refunded' do
        result = Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

        expect(result).to be_success
        expect(result.value).to be_refunded
        credit = Spree::StoreCredit.find_by(originator: return_record)
        expect(credit).to be_present
        expect(credit.amount).to eq(return_record.refund_total)
        # Credit writes no refund row, so naming the order is the only way the
        # order can tell it gave anything back.
        expect(credit.refunded_order).to eq(return_record.order)
      end

      it 'cancels the unused gift cards a refunded line issued, and leaves a spent one alone' do
        line = return_record.return_line_items.first
        line_item = line.line_item
        line_item.product.update_column(:gift_card, true)
        unused = Array.new(2) { Spree::GiftCard.create!(amount: 10, line_item: line_item, store: store) }
        spent = Spree::GiftCard.create!(
          line_item: line_item,
          store: store,
          amount: 50,
          amount_used: 5,
          status: 'partially_redeemed'
        )

        expect(Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')).to be_success

        expect(unused.map(&:reload).count(&:canceled?)).to eq(line.credited_quantity)
        expect(spent.reload.status).to eq('partially_redeemed')
      end

      it 'credits only the lines that actually arrived' do
        # Two of three announced units came back, so the third must not be
        # credited — the same rule resolve_amount applies to the money.
        line = return_record.return_line_items.first
        line.update!(quantity: 3, received_quantity: 2)
        # A second announced line the warehouse never received.
        unreceived = Spree::ReturnLineItem.create!(
          return: return_record,
          fulfillment_item: line.fulfillment_item,
          line_item: line.line_item,
          variant: line.variant,
          quantity: 1
        )

        order = return_record.order
        provider = instance_double(Spree::TaxProvider::Internal, refund: nil, estimate: nil, estimate_refund: nil)
        allow(order).to receive(:tax_provider).and_return(provider)
        allow_any_instance_of(Spree::Return).to receive(:order).and_return(order)

        Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

        expect(provider).to have_received(:refund) do |_order, lines, **|
          expect(lines).to include(line)
          expect(lines).not_to include(unreceived)
        end
      end

      it 'credits the returned items against the filed tax document' do
        order = return_record.order
        provider = instance_double(Spree::TaxProvider::Internal, refund: nil, estimate: nil, estimate_refund: nil)
        allow(order).to receive(:tax_provider).and_return(provider)
        allow_any_instance_of(Spree::Return).to receive(:order).and_return(order)

        Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

        expect(provider).to have_received(:refund).with(
          order, return_record.return_line_items.to_a,
          amount: return_record.refund_total, tax_date: order.completed_at
        )
      end

      # The money side pays nothing for a line the customer paid nothing for,
      # so the tax side must not claim one either.
      it 'leaves out a line that arrived but was worth nothing' do
        line = return_record.return_line_items.first
        free = Spree::ReturnLineItem.create!(
          return: return_record,
          fulfillment_item: line.fulfillment_item,
          line_item: line.line_item,
          variant: line.variant,
          quantity: 1
        )
        free.update!(received_quantity: 1, pre_tax_amount: 0)
        return_record.reload

        order = return_record.order
        provider = instance_double(Spree::TaxProvider::Internal, refund: nil, estimate: nil, estimate_refund: nil)
        allow(order).to receive(:tax_provider).and_return(provider)
        allow_any_instance_of(Spree::Return).to receive(:order).and_return(order)

        Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

        expect(provider).to have_received(:refund) do |_order, lines, **|
          expect(lines).to include(line)
          expect(lines).not_to include(free)
        end
      end

      # A partial refund must not hand the provider the returned lines with no
      # word of how little went back: crediting their full tax would reclaim tax
      # the merchant kept, and a return is marked refunded only once.
      it 'tells the provider how much was actually refunded' do
        order = return_record.order
        provider = instance_double(Spree::TaxProvider::Internal, refund: nil, estimate: nil, estimate_refund: nil)
        allow(order).to receive(:tax_provider).and_return(provider)
        allow_any_instance_of(Spree::Return).to receive(:order).and_return(order)

        part = (return_record.refund_total / 2).round(2)

        Spree::Returns::Refund.call(return_record: return_record, amount: part,
                                    refund_method: 'store_credit')

        expect(provider).to have_received(:refund).with(
          order, anything, amount: part, tax_date: order.completed_at
        )
      end

      # The refund dialog pre-fills the amount from the return and always
      # submits it, so a ceiling that still counted the announced units paid
      # for goods that never came back (V-3654).
      context 'when the warehouse counted fewer units than were announced' do
        before do
          return_record.return_line_items.first.
            update!(quantity: 3, received_quantity: 2, pre_tax_amount: 269.97)
          # Store credit is capped at what the order paid, so the order has to
          # have paid for the three units this return now claims.
          return_record.order.payments.completed.first.update_column(:amount, 500)
        end

        it 'credits only what arrived when the caller names no amount' do
          Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

          expect(Spree::StoreCredit.find_by(originator: return_record).amount).to eq(179.98)
        end

        it 'refuses an amount that counts units that never came back' do
          result = Spree::Returns::Refund.call(return_record: return_record, amount: 269.97,
                                               refund_method: 'store_credit')

          expect(result).to be_failure
          expect(result.error.value).to eq(:refund_exceeds_balance)
          expect(Spree::StoreCredit.where(originator: return_record)).to be_empty
        end
      end

      it 'lets a validate handler veto before any credit is issued' do
        Spree.hooks.register('returns.refund.validate') { |flow| flow.reject!('refunds on hold') }

        result = Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

        expect(result).to be_failure
        expect(Spree::StoreCredit.where(originator: return_record)).to be_empty
        expect(return_record.reload).to be_received
      end
    end

    context 'to the original payment' do
      before { allow_any_instance_of(Spree::Refund).to receive(:perform!).and_return(true) }

      it 'creates a refund against the completed payment' do
        result = Spree::Returns::Refund.call(return_record: return_record)

        expect(result).to be_success
        expect(return_record.reload.refunds).to be_present
        expect(return_record.refunds.first.originator).to eq(return_record)
      end
    end
  end

  # V-3725: a return refunded the price and kept the tax charged on top of it.
  describe 'giving back the tax the customer paid' do
    let(:order) do
      spree_orders(:other_shipped).tap do |order|
        order.line_items.sole.update!(price: 25)
        order.recalculate_totals!
      end
    end
    let(:line_item) { order.line_items.first }

    before do
      Spree::TaxLine.create!(
        provider_id: 'internal',
        order: order,
        line_item: line_item,
        amount: 2.5,
        rate: 0.1,
        label: 'Sales tax 10%'
      )
      order.payments.completed.first.update_column(:amount, 500)
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_return(true)
    end

    def received_return(quantity: 1, received: quantity)
      return_record = create_return(items: [{ fulfillment_item: fulfillment_items.first, quantity: quantity }]).value
      Spree::Returns::Approve.call(return_record: return_record)
      line = return_record.return_line_items.first
      Spree::Returns::Receive.call(return_record: return_record, items: [{ return_line_item: line, quantity: received }])
      return_record.reload
    end

    it 'opens the return with the tax beside the price' do
      line = create_return.value.return_line_items.first

      expect(line).to have_attributes(pre_tax_amount: 25, additional_tax_total: 2.5, included_tax_total: 0)
      expect(line.refund_amount).to eq(27.5)
      expect(line.tax_lines.credits.sole.amount).to eq(2.5)
    end

    it 'refunds the price and its tax by default' do
      return_record = received_return

      result = Spree::Returns::Refund.call(return_record: return_record)

      expect(result).to be_success
      expect(return_record.refunds.sole).to have_attributes(amount: 27.5, tax_amount: 2.5)
    end

    it 'refuses more than the price and its tax' do
      result = Spree::Returns::Refund.call(return_record: received_return, amount: 27.51)

      expect(result.error.value).to eq(:refund_exceeds_balance)
    end

    # A restocking fee kept: goods and tax are given back in the same proportion.
    it 'gives back the tax in proportion when less is refunded' do
      return_record = received_return

      Spree::Returns::Refund.call(return_record: return_record, amount: 25)

      expect(return_record.refunds.sole.tax_amount).to eq(2.27)
      expect(return_record.credited_tax_total).to eq(2.27)
    end

    it 'puts the tax back when a short refund fails' do
      return_record = received_return
      elsewhere = spree_orders(:shipped).payments.first

      result = Spree::Returns::Refund.call(return_record: return_record, amount: 25, payment: elsewhere)

      expect(result).to be_failure
      expect(return_record.reload.credited_tax_total).to eq(2.5)
    end

    it 'refunds through the one payment it is given' do
      return_record = received_return
      payment = order.payments.completed.first

      result = Spree::Returns::Refund.call(return_record: return_record, payment: payment)

      expect(result).to be_success
      expect(return_record.refunds.sole.payment).to eq(payment)
    end

    it 'gives back only the tax on the units that arrived' do
      line_item.update_columns(quantity: 3, price: 10)
      fulfillment_items.first.update_columns(quantity: 3)
      line_item.tax_lines.sole.update_columns(amount: 3)
      return_record = received_return(quantity: 3, received: 2)

      expect(return_record.refund_total).to eq(22)

      Spree::Returns::Refund.call(return_record: return_record, refund_method: 'store_credit')

      expect(Spree::StoreCredit.find_by(originator: return_record).amount).to eq(22)
      expect(return_record.credited_tax_total).to eq(2)
    end

    context 'with VAT included in the price' do
      before do
        line_item.update_columns(price: 30.26)
        line_item.tax_lines.sole.update_columns(amount: 5.66, rate: 0.23, included: true)
      end

      # It was refunded before, by accident: the before-tax figure held the
      # gross price.
      it 'holds the price before tax and the VAT inside it apart' do
        line = create_return.value.return_line_items.first

        expect(line).to have_attributes(pre_tax_amount: 24.6, included_tax_total: 5.66, additional_tax_total: 0)
        expect(line.refund_amount).to eq(30.26)
      end
    end

    # Opened before returns carried tax: no credit rows against a taxed line.
    it 'refunds a return opened before the fix exactly as it was opened' do
      return_record = received_return_of(order)

      Spree::Returns::Refund.call(return_record: return_record)

      expect(return_record.refunds.sole).to have_attributes(amount: 25, tax_amount: 0)
      expect(return_record.credited_tax_total).to eq(0)
    end

    it 'refuses to open a return whose tax could not be worked out' do
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate_refund).
        and_raise(Spree::Tax::ProviderUnavailable)

      result = create_return

      expect(result.error.value).to eq(:tax_provider_unavailable)
      expect(order.returns.reload).to be_empty
    end

    it 'still refunds when filing the credit fails' do
      return_record = received_return
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:refund).
        and_raise(Spree::Tax::ProviderUnavailable)
      allow(Rails.error).to receive(:report)

      expect(Spree::Returns::Refund.call(return_record: return_record)).to be_success
      expect(Rails.error).to have_received(:report).with(instance_of(Spree::Tax::ProviderUnavailable), any_args)
    end

    it 'takes the credit back when the return is canceled, without asking the tax service' do
      return_record = create_return.value
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate_refund).
        and_raise(Spree::Tax::ProviderUnavailable)

      expect(Spree::Returns::Cancel.call(return_record: return_record)).to be_success
      expect(return_record.credited_tax_total).to eq(0)
    end

    # The line that never arrived gives nothing back, tax included.
    it 'gives no tax back on a line that did not arrive' do
      line_item.update_columns(quantity: 2)
      fulfillment_items.first.update_columns(quantity: 2)
      line_item.tax_lines.sole.update_columns(amount: 5)
      return_record = create_return(items: [{ fulfillment_item: fulfillment_items.first, quantity: 1 }] * 2).value
      first, second = return_record.return_line_items.to_a
      Spree::Returns::Approve.call(return_record: return_record)
      Spree::Returns::Receive.call(return_record: return_record, items: [{ return_line_item: first, quantity: 1 },
                                                                         { return_line_item: second, quantity: 0 }])

      Spree::Returns::Refund.call(return_record: return_record.reload)

      expect(first.credited_tax_total).to eq(2.5)
      expect(second.credited_tax_total).to eq(0)
      expect(return_record.refunds.sole).to have_attributes(amount: 27.5, tax_amount: 2.5)
    end

    # A cent across two lines settles one of them at nothing, and the gateway
    # then refuses: the retry must still give that line's tax back.
    it 'still gives the tax back after a refund that failed at the gateway' do
      line_item.update_columns(quantity: 2)
      fulfillment_items.first.update_columns(quantity: 2)
      line_item.tax_lines.sole.update_columns(amount: 5)
      return_record = create_return(items: [{ fulfillment_item: fulfillment_items.first, quantity: 1 }] * 2).value
      Spree::Returns::Approve.call(return_record: return_record)
      Spree::Returns::Receive.call(return_record: return_record)
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_raise(Spree::Core::GatewayError, 'declined')
      Spree::Returns::Refund.call(return_record: return_record.reload, amount: 0.01)

      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_return(true)
      Spree::Returns::Refund.call(return_record: return_record.reload)

      expect(return_record.refunds.not_failed.sole).to have_attributes(amount: 55, tax_amount: 5)
      # The refused attempt is kept, failed, and gave nothing back.
      expect(return_record.refunds.where(status: 'failed').sole).to have_attributes(amount: 0.01, failure_reason: 'declined')
    end

    # The refund kept 2.27 of tax; rewriting the rows to 2.50 afterwards would
    # credit tax on money the merchant kept.
    it 'keeps the tax the refund carried when a later step fails' do
      return_record = received_return
      Spree.hooks.register('returns.refund.after_refund') { |flow| flow.reject!('ledger down') }

      result = Spree::Returns::Refund.call(return_record: return_record, amount: 25)

      expect(result).to be_failure
      expect(return_record.refunds.sole.tax_amount).to eq(2.27)
      expect(return_record.reload.credited_tax_total).to eq(2.27)
      expect(return_record).to be_refunded
    end

    it 'reports a tax service outage while putting the tax back, and still answers with the failure' do
      return_record = received_return
      elsewhere = spree_orders(:shipped).payments.first
      estimates = 0
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate_refund).and_wrap_original do |original, *args, **options|
        estimates += 1
        raise Spree::Tax::ProviderUnavailable if estimates > 1

        original.call(*args, **options)
      end
      allow(Rails.error).to receive(:report)

      result = Spree::Returns::Refund.call(return_record: return_record, amount: 25, payment: elsewhere)

      expect(result).to be_failure
      expect(result.error.value).to eq(:no_refundable_payments)
      expect(Rails.error).to have_received(:report).with(instance_of(Spree::Tax::ProviderUnavailable), any_args)
    end

    describe 'two refunds racing for one return' do
      # The second request passes its checks on a copy read before the first
      # one landed, then the first one refunds the return in full.
      def race(return_record, **arguments)
        raced = false
        Spree.hooks.register('returns.refund.before_refund') do
          next if raced

          raced = true
          Spree::Returns::Refund.call(return_record: Spree::Return.find(return_record.id), **arguments)
        end

        Spree::Returns::Refund.call(return_record: return_record, **arguments)
      end

      it 'refuses the stale one before it pays the return a second time' do
        return_record = received_return

        result = race(return_record, amount: 25)

        expect(result.error.value).to eq(:not_received)
        expect(return_record.refunds.reload.map(&:amount)).to eq([25])
        expect(return_record.reload.credited_tax_total).to eq(2.27)
      end

      it 'refuses the stale one before it issues a second store credit' do
        return_record = received_return

        result = race(return_record, refund_method: 'store_credit')

        expect(result.error.value).to eq(:not_received)
        expect(Spree::StoreCredit.where(originator: return_record).map(&:amount)).to eq([27.5])
      end
    end

    it 'leaves the return refundable when the gateway declines' do
      return_record = received_return
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_raise(Spree::Core::GatewayError, 'declined')

      expect(Spree::Returns::Refund.call(return_record: return_record, amount: 25)).to be_failure
      expect(return_record.reload).to be_received
      expect(return_record.refunded_at).to be_nil
      expect(return_record.credited_tax_total).to eq(2.5)
    end

    # Reopened first, the return could take a new refund whose tax rows the
    # late restore would then overwrite.
    it 'puts the tax back before the return can be refunded again' do
      return_record = received_return
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_raise(Spree::Core::GatewayError, 'declined')
      status_at_restore = []
      allow(return_record).to receive(:settle_tax!).and_wrap_original do |original, **options|
        status_at_restore << Spree::Return.find(return_record.id).status if options.empty?
        original.call(**options)
      end

      expect(Spree::Returns::Refund.call(return_record: return_record, amount: 25)).to be_failure
      expect(status_at_restore).to eq(['refunded'])
      expect(return_record.reload).to be_received
      expect(return_record.credited_tax_total).to eq(2.5)
    end

    # A concurrent refund took the payment's balance after the pre-flight
    # check, so the row was refused before the gateway was asked.
    it 'leaves the return refundable when the refund row is refused before the gateway' do
      return_record = received_return
      refused = Spree::Refund.new
      allow(Spree).to receive(:refund_create_workflow).and_return(->(**) { raise ActiveRecord::RecordInvalid, refused })

      result = Spree::Returns::Refund.call(return_record: return_record, amount: 25)

      expect(result).to be_failure
      expect(result.error.value).to eq(:refund_exceeds_balance)
      expect(return_record.reload).to be_received
      expect(return_record.refunded_at).to be_nil
      expect(return_record.credited_tax_total).to eq(2.5)
    end

    # Another record can fail after the gateway accepted the credit (an
    # override of the refund tracking hook, say), so the money may have moved.
    it 'keeps the return refunded when a record other than the refund row is refused' do
      return_record = received_return
      allow(Spree).to receive(:refund_create_workflow).and_return(->(**) { raise ActiveRecord::RecordInvalid, return_record.order })

      expect { Spree::Returns::Refund.call(return_record: return_record, amount: 25) }.to raise_error(ActiveRecord::RecordInvalid)
      expect(return_record.reload).to be_refunded
      expect(return_record.credited_tax_total).to eq(2.27)
    end

    # The gateway may have credited the card; reopening would let it be paid twice.
    it 'keeps the return refunded when the gateway outcome is unknown' do
      return_record = received_return
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_raise(Spree::Core::GatewayConnectionError, 'timed out')

      expect(Spree::Returns::Refund.call(return_record: return_record, amount: 25)).to be_failure
      expect(return_record.reload).to be_refunded
      expect(return_record.credited_tax_total).to eq(2.27)
    end

    it 'keeps the return refunded when the gateway call raises' do
      return_record = received_return
      allow_any_instance_of(Spree::Refund).to receive(:perform!).and_raise(Net::ReadTimeout)

      expect { Spree::Returns::Refund.call(return_record: return_record, amount: 25) }.to raise_error(Net::ReadTimeout)
      expect(return_record.reload).to be_refunded
      expect(return_record.credited_tax_total).to eq(2.27)
    end
  end

  describe Spree::Returns::Cancel do
    it 'cancels a requested return' do
      return_record = create_return.value

      result = Spree::Returns::Cancel.call(return_record: return_record, reason: 'changed their mind')

      expect(result).to be_success
      expect(result.value).to be_canceled
      expect(result.value.memo).to include('changed their mind')
    end

    # Once the merchant holds the goods, the way out is a refund.
    it 'refuses a return that was already received' do
      received = received_return_of(spree_orders(:shipped))

      expect(Spree::Returns::Cancel.call(return_record: received)).to be_failure
    end

    # The customer withdraws only what the merchant has not acted on.
    it 'refuses a status the caller narrowed away' do
      approved = create_return.value.tap { |r| r.update_columns(status: 'approved', approved_at: Time.current) }

      expect(Spree::Returns::Cancel.call(return_record: approved, only_from: %w[requested])).to be_failure
      expect(approved.reload).to be_approved
    end

    it 'allows nothing when the caller narrows to no status at all' do
      expect(Spree::Returns::Cancel.call(return_record: create_return.value, only_from: [])).to be_failure
    end

    # A merchant approving between the check and the write must win.
    it 're-checks the status under the row lock' do
      return_record = create_return.value
      Spree::Return.where(id: return_record.id).update_all(status: 'approved')

      result = Spree::Returns::Cancel.call(return_record: return_record, only_from: %w[requested])

      expect(result).to be_failure
      expect(return_record.reload).to be_approved
    end

    it 'frees the quantity for a new return request' do
      create_return.value.then { |r| Spree::Returns::Cancel.call(return_record: r) }

      expect(create_return).to be_success
    end

    # A customer who abandons a return must not be left holding live prepaid
    # postage: the label still works and the merchant is still paying for it.
    it 'gives back the postage on a prepaid label' do
      return_record = create_return.value
      label = Spree::ShippingLabel.create!(
        source: 'purchased',
        status: 'purchased',
        carrier: 'ups',
        service: 'Ground',
        tracking_number: '1Z879E93034681',
        external_id: 'shp_1',
        cost: 7.25,
        currency: 'USD',
        format: 'pdf',
        owner: return_record,
        store: store
      )
      allow(Spree.shipping_label_refund_workflow).to receive(:call).and_call_original

      Spree::Returns::Cancel.call(return_record: return_record)

      expect(Spree.shipping_label_refund_workflow).to have_received(:call).
        with(shipping_label: label)
    end

    it 'cancels even when the carrier refuses the refund' do
      return_record = create_return.value
      Spree::ShippingLabel.create!(
        source: 'purchased',
        status: 'purchased',
        carrier: 'ups',
        service: 'Ground',
        tracking_number: '1Z879E93034682',
        external_id: 'shp_2',
        cost: 7.25,
        currency: 'USD',
        format: 'pdf',
        owner: return_record,
        store: store
      )
      allow(Spree.shipping_label_refund_workflow).to receive(:call).
        and_return(Spree::ServiceModule::Result.new(false, nil, 'carrier said no'))
      allow(Rails.error).to receive(:report)

      expect(Spree::Returns::Cancel.call(return_record: return_record)).to be_success
      expect(Rails.error).to have_received(:report)
    end
  end
end
