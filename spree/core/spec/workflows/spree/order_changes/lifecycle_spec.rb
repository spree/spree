require 'spec_helper'

RSpec.describe 'Spree::OrderChanges workflows' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed_pair) }
  let(:line_item) { order.line_items.first }
  let(:admin) { spree_admin_users(:admin) }

  # Only this spec's own keys: clearing every hook would also drop the
  # handlers the engine registers at boot.
  around do |example|
    order_change_hooks = -> { Spree.hooks.keys.grep(/\Aorder_changes\./).each { |key| Spree.hooks.unregister(key) } }
    order_change_hooks.call
    example.run
  ensure
    order_change_hooks.call
  end

  def approved_claim(order)
    line_item = order.line_items.first
    Spree::Claim.create!(
      store: store,
      order: order,
      status: 'approved',
      approved_at: Time.current,
      claim_line_items: [Spree::ClaimLineItem.new(line_item: line_item, quantity: 1, refund_amount: line_item.price)]
    )
  end

  def begin_change(target = order)
    Spree::OrderChanges::Begin.call(order: target, requested_by: admin).value
  end

  def requested_change(*actions)
    change = begin_change
    actions.each { |action| Spree::OrderChanges::AddAction.call(order_change: change, **action) }
    Spree::OrderChanges::Request.call(order_change: change)
    change.reload
  end

  describe Spree::OrderChanges::Begin do
    it 'opens a pending change set recording who asked' do
      result = Spree::OrderChanges::Begin.call(order: order, requested_by: admin)

      expect(result).to be_success
      expect(result.value).to be_pending
      expect(result.value.requested_by).to eq(admin)
    end

    it 'refuses an order that is not placed' do
      result = Spree::OrderChanges::Begin.call(order: spree_orders(:empty))

      expect(result).to be_failure
      expect(result.error.value).to eq(:order_change_order_not_placed)
    end

    it 'refuses a second open set on the same order' do
      begin_change

      result = Spree::OrderChanges::Begin.call(order: order)

      expect(result).to be_failure
      expect(result.error.value).to eq(:order_change_in_progress)
    end

    it 'refuses a return, exchange or claim from another order' do
      claim = approved_claim(spree_orders(:placed))

      expect { Spree::OrderChanges::Begin.call(order: order, post_sale_record: claim) }.
        to raise_error(ArgumentError, /another order/)
    end

    it 'opens a new set once the previous one is closed' do
      Spree::OrderChanges::Cancel.call(order_change: begin_change)

      expect(Spree::OrderChanges::Begin.call(order: order)).to be_success
    end
  end

  describe Spree::OrderChanges::AddAction do
    let(:order_change) { begin_change }

    it 'appends an action without touching the order' do
      result = Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'update_item',
                                                   line_item: line_item, quantity: 5)

      expect(result).to be_success
      expect(result.value.variant).to eq(line_item.variant)
      expect(line_item.reload.quantity).not_to eq(5)
    end

    it 'refuses a restock on a claim, which keeps the goods it is about' do
      claim = approved_claim(order)
      change = Spree::OrderChanges::Begin.call(order: order, post_sale_record: claim).value

      result = Spree::OrderChanges::AddAction.call(order_change: change, kind: 'receive_item',
                                                   variant: line_item.variant, quantity: 1)

      expect(result).to be_failure
    end

    it 'refuses a line item from another order' do
      other = spree_orders(:placed)

      result = Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'remove_item',
                                                   line_item: other.line_items.first)

      expect(result).to be_failure
      expect(order_change.actions.reload).to be_empty
    end

    it 'refuses a kind nothing applies' do
      result = Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'add_discount')

      expect(result).to be_failure
    end

    it 'lets an extension veto the action' do
      Spree.hooks.register('order_changes.add_action.validate') do |workflow|
        workflow.reject!('Orders are locked a day after placement') if workflow.kind == 'add_item'
      end

      result = Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'add_item',
                                                   variant: spree_variants(:large_mug), quantity: 1)

      expect(result).to be_failure
      expect(result.error.to_s).to include('locked')

      # Nor is it saved with the set when the set moves on.
      Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'remove_item', line_item: line_item)
      Spree::OrderChanges::Request.call(order_change: order_change)
      expect(order_change.actions.reload.map(&:kind)).to eq(['remove_item'])
    end

    it 'refuses a set that was already submitted' do
      Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'remove_item', line_item: line_item)
      Spree::OrderChanges::Request.call(order_change: order_change)

      result = Spree::OrderChanges::AddAction.call(order_change: order_change, kind: 'remove_item', line_item: line_item)

      expect(result.error.value).to eq(:order_change_not_pending)
    end
  end

  describe Spree::OrderChanges::Request do
    it 'refuses an empty set' do
      result = Spree::OrderChanges::Request.call(order_change: begin_change)

      expect(result.error.value).to eq(:order_change_empty)
    end

    it 'submits the set and announces it' do
      change = begin_change
      Spree::OrderChanges::AddAction.call(order_change: change, kind: 'remove_item', line_item: line_item)

      expect { Spree::OrderChanges::Request.call(order_change: change) }.
        to change { change.reload.status }.from('pending').to('requested')
    end
  end

  describe Spree::OrderChanges::Confirm do
    it 'applies a quantity change and leaves the difference due' do
      order = spree_orders(:ready_to_ship)
      line_item = order.line_items.first
      change = Spree::OrderChanges::Apply.call(
        order: order, confirm: false, actions: [{ kind: 'update_item', line_item: line_item, quantity: 2 }]
      ).value
      previous_total = order.total

      workflow = Spree::OrderChanges::Confirm.new
      result = workflow.call(order_change: change, confirmed_by: admin)

      expect(result).to be_success
      expect(change.reload).to be_confirmed
      expect(line_item.reload.quantity).to eq(2)
      expect(order.reload.total).to be > previous_total
      expect(workflow.balance_delta).to eq(order.total - previous_total)
      expect(order.payment_status).to eq('partially_paid')
      expect(change).to have_attributes(confirmed_by: admin, previous_total: previous_total, new_total: order.total,
                                        balance_delta: workflow.balance_delta)
    end

    it 'removes a line' do
      change = requested_change(kind: 'remove_item', line_item: line_item)

      Spree::OrderChanges::Confirm.call(order_change: change)

      expect(order.reload.line_items).not_to include(line_item)
    end

    it 'tops up a line when the added variant is already on the order' do
      change = requested_change(kind: 'add_item', variant: line_item.variant, quantity: 2)

      Spree::OrderChanges::Confirm.call(order_change: change)

      expect(line_item.reload.quantity).to eq(3)
    end

    it 'records the line each addition landed on' do
      variant = spree_variants(:large_mug)
      change = requested_change({ kind: 'add_item', variant: variant, quantity: 1 },
                                { kind: 'add_item', variant: line_item.variant, quantity: 1 })

      Spree::OrderChanges::Confirm.call(order_change: change)

      added = order.reload.line_items.find_by(variant: variant)
      expect(change.actions.reload.map(&:line_item)).to contain_exactly(added, line_item)
    end

    it 'taxes a line added to a placed order' do
      variant = spree_variants(:large_poster)
      Spree::TaxRate.create!(name: 'US', amount: 0.1, tax_category: variant.tax_category, country_code: 'US')
      order.recalculate_totals!
      previous_tax = order.reload.additional_tax_total

      Spree::OrderChanges::Confirm.call(order_change: requested_change(kind: 'add_item', variant: variant, quantity: 1))

      expect(order.reload.line_items.find_by(variant: variant).additional_tax_total).to eq(1)
      expect(order.additional_tax_total).to eq(previous_tax + 1)
    end

    it 'never re-prices a negotiated line' do
      line_item.update_columns(price: 3.33, price_source: Spree::LineItem::MANUAL_PRICE_SOURCE)
      change = requested_change(kind: 'update_item', line_item: line_item, quantity: 4)

      Spree::OrderChanges::Confirm.call(order_change: change)

      expect(line_item.reload.price).to eq(3.33)
      expect(line_item.quantity).to eq(4)
    end

    # Stock is not held while a set waits, so confirm is where a sold-out
    # addition is caught.
    it 'fails without applying anything when an addition is out of stock' do
      variant = spree_variants(:large_mug)
      variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      change = requested_change({ kind: 'remove_item', line_item: line_item },
                                { kind: 'add_item', variant: variant, quantity: 1 })

      result = Spree::OrderChanges::Confirm.call(order_change: change)

      expect(result).to be_failure
      expect(change.reload).to be_requested
      expect(order.reload.line_items).to include(line_item)
    end

    it 'rolls the whole change back when a before_confirm handler vetoes it' do
      Spree.hooks.register('order_changes.confirm.before_confirm') { |workflow| workflow.reject!('Over credit limit') }
      change = requested_change(kind: 'update_item', line_item: line_item, quantity: 9)

      result = Spree::OrderChanges::Confirm.call(order_change: change)

      expect(result).to be_failure
      expect(line_item.reload.quantity).to eq(1)
      expect(change.reload).to be_requested
    end

    # A double-clicked confirm: the second request loaded the set before the
    # first applied it.
    it 'applies a set once when it is confirmed twice' do
      change = requested_change(kind: 'add_item', variant: line_item.variant, quantity: 2)
      stale = Spree::OrderChange.find(change.id)

      Spree::OrderChanges::Confirm.call(order_change: change)
      result = Spree::OrderChanges::Confirm.call(order_change: stale)

      expect(result.error.value).to eq(:order_change_not_requested)
      expect(line_item.reload.quantity).to eq(3)
    end

    it 'refuses a line that was removed some other way since the set was requested' do
      change = requested_change(kind: 'update_item', line_item: line_item, quantity: 4)
      line_item.destroy!

      result = Spree::OrderChanges::Confirm.call(order_change: change)

      expect(result.error.value).to eq(:order_change_line_item_gone)
      expect(order.reload.line_items.map(&:variant_id)).not_to include(line_item.variant_id)
    end

    # The API confirms inside its own order lock; a half-applied edit must not
    # be left behind for that transaction to commit.
    it 'leaves nothing applied when it fails inside a caller transaction' do
      variant = spree_variants(:large_mug)
      variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      change = requested_change({ kind: 'update_item', line_item: line_item, quantity: 4 },
                                { kind: 'add_item', variant: variant, quantity: 1 })

      ApplicationRecord.transaction { Spree::OrderChanges::Confirm.call(order_change: change) }

      expect(line_item.reload.quantity).to eq(1)
      expect(change.reload).to be_requested
    end

    it 'refuses a set that was not submitted' do
      result = Spree::OrderChanges::Confirm.call(order_change: begin_change)

      expect(result.error.value).to eq(:order_change_not_requested)
    end
  end

  describe Spree::OrderChanges::Cancel do
    it 'closes an open set and keeps it' do
      change = begin_change

      expect(Spree::OrderChanges::Cancel.call(order_change: change, canceled_by: admin)).to be_success
      expect(change.reload).to be_canceled
      expect(change.canceled_by).to eq(admin)
    end

    it 'never overwrites a set confirmed since it was loaded' do
      change = requested_change(kind: 'remove_item', line_item: line_item)
      stale = Spree::OrderChange.find(change.id)
      Spree::OrderChanges::Confirm.call(order_change: change)

      expect(Spree::OrderChanges::Cancel.call(order_change: stale)).to be_failure
      expect(change.reload).to be_confirmed
    end

    it 'refuses a confirmed set' do
      change = requested_change(kind: 'remove_item', line_item: line_item)
      Spree::OrderChanges::Confirm.call(order_change: change)

      expect(Spree::OrderChanges::Cancel.call(order_change: change).error.value).to eq(:order_change_not_open)
    end
  end

  describe 'discount actions' do
    def apply(*actions)
      Spree::OrderChanges::Apply.call(order: order, actions: actions, requested_by: admin)
    end

    def manual_discount
      Spree.order_discount_create_service.call(order: order, label: 'Goodwill', value: 1, line_item: line_item).value.sole
    end

    it 'adds a manual discount to a line and lowers the total' do
      previous_total = order.total

      result = apply({ kind: 'add_discount', label: 'Goodwill', value: '2.00', line_item: line_item })

      expect(result).to be_success
      expect(order.reload.discounts.manual.sole).to have_attributes(label: 'Goodwill', amount: -2, line_item_id: line_item.id)
      expect(order.total).to eq(previous_total - 2)
      expect(result.value.actions.sole).to have_attributes(kind: 'add_discount', value_type: 'flat')
    end

    # Applied after the item edits, so the new line takes its share.
    it 'spreads an order-level discount over the lines as the change leaves them' do
      variant = spree_variants(:large_mug)

      apply({ kind: 'add_item', variant: variant, quantity: 1 },
            { kind: 'add_discount', label: 'Ten off', value: 10, value_type: 'percent' })

      added = order.reload.line_items.find_by(variant: variant)
      expect(order.discounts.manual.map(&:line_item_id)).to include(added.id)
    end

    it 'sizes a line discount on the quantity the same change gives the line' do
      line_item.update_columns(quantity: 1)
      new_quantity_amount = line_item.price * 2

      apply({ kind: 'update_item', line_item: line_item, quantity: 2 },
            { kind: 'add_discount', label: 'Half off', value: 50, value_type: 'percent', line_item: line_item })

      expect(order.reload.discounts.manual.sole.amount).to eq(-(new_quantity_amount / 2))
    end

    it 'changes and removes a manual discount' do
      discount = manual_discount

      apply({ kind: 'update_discount', discount: discount, amount: -0.5, label: 'Smaller' })
      expect(discount.reload).to have_attributes(amount: -0.5, label: 'Smaller')

      removed = apply({ kind: 'remove_discount', discount: discount })
      expect(order.reload.discounts.manual).to be_empty
      expect(removed.value.actions.sole).to have_attributes(label: 'Smaller', amount: -0.5)
    end

    it 'keeps what the removed discount said, not what the caller sent' do
      removed = apply({ kind: 'remove_discount', discount: manual_discount, label: 'Other', amount: -9 })

      expect(removed.value.actions.sole).to have_attributes(label: 'Goodwill', amount: -1)
    end

    it 'records the discount it removed, not a fee the caller also named' do
      fee = order.fees.create!(label: 'Handling', kind: 'handling', amount: 5)

      removed = apply({ kind: 'remove_discount', discount: manual_discount, fee: fee })

      expect(removed.value.actions.sole).to have_attributes(label: 'Goodwill', amount: -1, fee_kind: nil)
    end

    it 'names the discount a change of amount is about' do
      result = apply({ kind: 'update_discount', discount: manual_discount, amount: -0.5 })

      expect(result.value.actions.sole).to have_attributes(label: 'Goodwill', amount: -0.5)
    end

    it 'records a removed discount as an earlier action of the change left it' do
      discount = manual_discount

      result = apply({ kind: 'update_discount', discount: discount, label: 'Smaller', amount: -0.5 },
                     { kind: 'remove_discount', discount: discount })

      expect(result.value.actions.find_by(kind: 'remove_discount')).to have_attributes(label: 'Smaller', amount: -0.5)
    end

    it 'refuses to change or remove a discount the same change has already removed' do
      discount = manual_discount

      %w[update_discount remove_discount].each do |kind|
        result = apply({ kind: 'remove_discount', discount: discount }, { kind: kind, discount: discount, amount: -0.5 })

        expect(result.error.value).to eq(:order_change_line_item_gone)
        expect(order.reload.discounts.manual.sole.amount).to eq(-1)
        discount.reload
      end
    end

    it 'refuses a promotion discount, which recalculation owns' do
      promotion_row = order.discounts.create!(line_item: line_item, label: 'Promo', amount: -1, kind: 'promotion')

      result = apply({ kind: 'remove_discount', discount: promotion_row })

      expect(result).to be_failure
      expect(promotion_row.reload).to be_persisted
    end

    it 'refuses a discount from another order' do
      other = spree_orders(:placed)
      foreign = other.discounts.create!(line_item: other.line_items.first, label: 'Theirs', amount: -1, kind: 'manual')

      expect(apply({ kind: 'remove_discount', discount: foreign })).to be_failure
      expect(foreign.reload).to be_persisted
    end

    it 'refuses a discount on a line the same change removes' do
      result = apply({ kind: 'remove_item', line_item: line_item },
                     { kind: 'add_discount', label: 'Goodwill', value: 1, line_item: line_item })

      expect(result).to be_failure
      expect(order.reload.discounts).to be_empty
      expect(order.line_items).to include(line_item)
    end

    it 'refuses a discount worth nothing' do
      expect(apply({ kind: 'add_discount', label: 'Zero', value: 0 })).to be_failure
      expect(order.reload.order_changes).to be_empty
    end

    it 'previews a discount without keeping it' do
      previous_total = order.total

      result = Spree::OrderChanges::Preview.call(order: order, actions: [{ kind: 'add_discount', label: 'Goodwill', value: 3 }])

      expect(result.value.balance_delta).to eq(-3)
      expect(order.reload.discounts).to be_empty
      expect(order.total).to eq(previous_total)
    end
  end

  describe 'fee actions' do
    def apply(*actions)
      Spree::OrderChanges::Apply.call(order: order, actions: actions, requested_by: admin)
    end

    let(:fulfillment) { order.fulfillments.first }
    let(:fee) { order.fees.create!(label: 'Handling', kind: 'handling', amount: 5) }

    it 'adds a fee to the order, a line or a parcel, and says which fee it made' do
      previous_total = order.total

      result = apply({ kind: 'add_fee', label: 'Rush', amount: '2.00' },
                     { kind: 'add_fee', label: 'Gift wrap', amount: '3.50', fee_kind: 'gift_wrap', line_item: line_item },
                     { kind: 'add_fee', label: 'Crate', amount: '1.00', fee_kind: 'handling', fulfillment: fulfillment })

      expect(result).to be_success
      expect(order.reload.fees.map { |row| [row.label, row.kind, row.amount, row.adjustable] }).to contain_exactly(
        ['Rush', 'surcharge', 2, nil], ['Gift wrap', 'gift_wrap', 3.5, line_item], ['Crate', 'handling', 1, fulfillment]
      )
      expect(order.total).to eq(previous_total + 6.5)
      expect(result.value.actions.map(&:fee)).to match_array(order.fees)
    end

    it 'changes and removes a fee, keeping what the removed one said' do
      apply({ kind: 'update_fee', fee: fee, amount: 8, label: 'Careful handling' })
      expect(fee.reload).to have_attributes(amount: 8, label: 'Careful handling', kind: 'handling')

      removed = apply({ kind: 'remove_fee', fee: fee, label: 'Something else', amount: 1 })
      expect(order.reload.fees).to be_empty
      expect(removed.value.actions.reload.sole).to have_attributes(label: 'Careful handling', amount: 8, fee_kind: 'handling', fee_id: fee.id)
    end

    it 'refuses a fee or parcel from another order' do
      other = spree_orders(:placed)
      foreign = other.fees.create!(label: 'Theirs', kind: 'handling', amount: 1)

      expect(apply({ kind: 'remove_fee', fee: foreign })).to be_failure
      expect(apply({ kind: 'add_fee', label: 'Crate', amount: 1, fulfillment: other.fulfillments.first })).to be_failure
      expect(foreign.reload).to be_persisted
      expect(order.reload.fees).to be_empty
    end

    # An extension may require its own attribute, so it has to be there when the fee is saved.
    it 'saves the fee with the attributes an extension adds' do
      apply({ kind: 'add_fee', label: 'Crate', amount: 1, extension_attributes: { 'metadata' => { 'cost_center' => 'A1' } } })

      expect(order.reload.fees.sole.metadata).to eq({ 'cost_center' => 'A1' })
    end

    it 'refuses a fee on both a line and a parcel' do
      result = apply({ kind: 'add_fee', label: 'Crate', amount: 1, line_item: line_item, fulfillment: fulfillment })

      expect(result.error.value.of_kind?(:fulfillment, :present)).to be(true)
      expect(order.reload.fees).to be_empty
    end

    it 'refuses a fee on a line the same change removes' do
      result = apply({ kind: 'remove_item', line_item: line_item },
                     { kind: 'add_fee', label: 'Gift wrap', amount: 1, line_item: line_item })

      expect(result.error.value).to eq(:order_change_fee_gone)
      expect(order.reload.line_items).to include(line_item)
    end

    it 'refuses to change or remove a fee the same change has already removed' do
      %w[update_fee remove_fee].each do |kind|
        result = apply({ kind: 'remove_fee', fee: fee }, { kind: kind, fee: fee, amount: 1 })

        expect(result.error.value).to eq(:order_change_fee_gone)
        expect(order.reload.fees.sole.amount).to eq(5)
        fee.reload
      end
    end

    it 'names the fee a change of kind is about' do
      result = apply({ kind: 'update_fee', fee: fee, fee_kind: 'duty' })

      expect(result.value.actions.sole).to have_attributes(label: fee.label, amount: nil, fee_kind: 'duty')
    end

    it 'records a removed fee as an earlier action of the change left it' do
      result = apply({ kind: 'update_fee', fee: fee, label: 'Rush', amount: 8 }, { kind: 'remove_fee', fee: fee })

      expect(result.value.actions.find_by(kind: 'remove_fee')).to have_attributes(label: 'Rush', amount: 8, fee_kind: fee.kind)
    end

    it 'removes a fee whose kind is no longer registered' do
      fee.update_column(:kind, 'retired')

      expect(apply({ kind: 'remove_fee', fee: fee })).to be_success
      expect(order.reload.fees).to be_empty
    end

    it 'refuses a waiting change whose fee is gone when it is confirmed' do
      waiting = Spree::OrderChanges::Apply.call(order: order, confirm: false, actions: [{ kind: 'update_fee', fee: fee, amount: 1 }]).value
      fee.destroy!

      result = Spree::OrderChanges::Confirm.call(order_change: Spree::OrderChange.find(waiting.id))

      expect(result.error.value).to eq(:order_change_fee_gone)
      expect(waiting.reload).to be_requested
    end

    it 'refuses a negative fee, an unknown kind and an update that changes nothing' do
      expect(apply({ kind: 'add_fee', label: 'Credit', amount: -1 })).to be_failure
      expect(apply({ kind: 'add_fee', label: 'Mystery', amount: 1, fee_kind: 'nonsense' })).to be_failure
      expect(apply({ kind: 'update_fee', fee: fee })).to be_failure
      expect(order.reload.order_changes).to be_empty
    end

    it 'previews a fee without keeping it' do
      result = Spree::OrderChanges::Preview.call(order: order, actions: [{ kind: 'add_fee', label: 'Rush', amount: 3 }])

      expect(result.value.balance_delta).to eq(3)
      expect(order.reload.fees).to be_empty
    end
  end

  describe Spree::OrderChanges::Preview do
    it 'reports the totals the change would produce without keeping any of it' do
      previous_total = order.total

      result = Spree::OrderChanges::Preview.call(
        order: order, actions: [{ kind: 'update_item', line_item: line_item, quantity: 3 }]
      )

      expect(result).to be_success
      preview = result.value
      expect(preview.previous_total).to eq(previous_total)
      expect(preview.item_total).to eq(order.line_items.sum(&:amount) + (line_item.price * 2))
      expect(preview.balance_delta).to be_positive
      expect(line_item.reload.quantity).to eq(1)
      expect(order.reload.total).to eq(previous_total)
      expect(Spree::OrderChange.count).to eq(0)
    end

    # A preview Save would refuse is worse than none: it shows a clean new
    # total for an edit the merchant then cannot make.
    it 'is refused for the same reasons Save is' do
      Spree.hooks.register('order_changes.add_action.validate') { |workflow| workflow.reject!('Locked') }

      result = Spree::OrderChanges::Preview.call(order: order, actions: [{ kind: 'remove_item', line_item: line_item }])

      expect(result).to be_failure
      expect(result.error.to_s).to include('Locked')
    end

    it 'fires no lifecycle hooks' do
      fired = []
      Spree.hooks.register('order_changes.begin.after_begin') { fired << :begin }
      Spree.hooks.register('order_changes.request.after_request') { fired << :request }

      Spree::OrderChanges::Preview.call(order: order, actions: [{ kind: 'remove_item', line_item: line_item }])

      expect(fired).to be_empty
    end

    it 'is refused while another change is open' do
      begin_change

      result = Spree::OrderChanges::Preview.call(order: order, actions: [{ kind: 'remove_item', line_item: line_item }])

      expect(result.error.value).to eq(:order_change_in_progress)
    end

    it 'leaves the caller order instance untouched' do
      Spree::OrderChanges::Preview.call(order: order, actions: [{ kind: 'remove_item', line_item: line_item }])

      expect(order.line_items).to include(line_item)
      expect(order.order_changes).to be_empty
    end
  end

  describe Spree::OrderChanges::Apply do
    it 'opens, submits and confirms in one call' do
      result = Spree::OrderChanges::Apply.call(
        order: order, requested_by: admin,
        actions: [{ kind: 'update_item', line_item: line_item, quantity: 2 }]
      )

      expect(result).to be_success
      expect(result.value).to be_confirmed
      expect(result.value.confirmed_by).to eq(admin)
      expect(line_item.reload.quantity).to eq(2)
    end

    it 'leaves the set requested when asked not to confirm' do
      result = Spree::OrderChanges::Apply.call(
        order: order, confirm: false, actions: [{ kind: 'remove_item', line_item: line_item }]
      )

      expect(result.value).to be_requested
      expect(order.reload.line_items).to include(line_item)
    end

    it 'leaves no open set behind when any step fails' do
      result = Spree::OrderChanges::Apply.call(
        order: order, actions: [{ kind: 'update_item', line_item: line_item, quantity: 2 },
                                { kind: 'update_item', line_item: line_item, quantity: -1 }]
      )

      expect(result).to be_failure
      expect(order.order_changes.reload).to be_empty
      expect(line_item.reload.quantity).to eq(1)
    end
  end
end
