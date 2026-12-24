require 'spec_helper'

describe Spree::StockLevel, type: :model do
  use_record_fixtures

  subject { spree_stock_levels(:lamp) }

  let(:stock_location) { spree_stock_locations(:shop) }

  let(:new_record) do
    warehouse = Spree::StockLocation.create!(name: 'Depot', propagate_all_variants: false)
    Spree::StockLevel.new(stock_location: warehouse, variant: spree_variants(:shirt), count_on_hand: 10)
  end

  it_behaves_like 'metadata'
  it_behaves_like 'lifecycle events'

  # The rename would otherwise silently unsubscribe every webhook endpoint a
  # merchant had pointed at stock_item.*. Both names ship for one release.
  describe 'legacy stock_item events', events: true do
    let!(:stock_level) { spree_stock_levels(:shirt) }

    before do
      Spree::Events.reset!
      allow(Spree::Events).to receive(:enabled?).and_return(true)
    end

    after { Spree::Events.reset! }

    # One subscription set per example: calling this twice would count every
    # event twice over.
    def names_published
      received = []
      %w[stock_level stock_item].each do |prefix|
        %w[created updated deleted].each do |suffix|
          Spree::Events.subscribe("#{prefix}.#{suffix}", async: false) { |event| received << event.name }
        end
      end
      Spree::Events.activate!
      yield
      received
    end

    # Creating a level propagates more of them across the store's locations,
    # so what matters is that the two names come out in step.
    it 'publishes created under both names' do
      names = names_published { stock_location.stock_levels.create!(variant: spree_variants(:shirt)) }

      expect(names).to include('stock_level.created', 'stock_item.created')
      expect(names.count('stock_item.created')).to eq(names.count('stock_level.created'))
    end

    it 'publishes updated under both names' do
      names = names_published { stock_level.update!(backorderable: !stock_level.backorderable) }

      expect(names).to contain_exactly('stock_level.updated', 'stock_item.updated')
    end

    it 'publishes deleted under both names' do
      names = names_published { stock_level.destroy! }

      expect(names).to contain_exactly('stock_level.deleted', 'stock_item.deleted')
    end

    it 'carries the same payload on both' do
      payloads = {}
      %w[stock_level.created stock_item.created].each do |name|
        Spree::Events.subscribe(name, async: false) { |event| payloads[name] = event.payload }
      end
      Spree::Events.activate!

      stock_location.stock_levels.create!(variant: spree_variants(:shirt))

      expect(payloads['stock_item.created']).to eq(payloads['stock_level.created'])
    end

    # The legacy twin follows whatever the real name did, so the touch-only
    # guard in Publishable is not defeated by publishing around it.
    it 'stays silent on a touch-only save' do
      names = names_published { stock_level.touch }

      expect(names).to be_empty
    end

    it 'leaves events this model does not own alone' do
      Spree::Events.catalog.declare(Spree::StockLevel, :custom)
      received = []
      Spree::Events.subscribe('stock_item.custom', async: false) { |event| received << event.name }
      Spree::Events.activate!

      stock_level.publish_event('stock_level.custom')

      expect(received).to be_empty
    end
  end

  context 'available to be included in shipment' do
    context 'has stock' do
      it { expect(subject).to be_available }
    end

    context 'backorderable' do
      before { subject.backorderable = true }

      it { expect(subject).to be_available }
    end

    context 'no stock and not backorderable' do
      before do
        subject.backorderable = false
        allow(subject).to receive_messages(count_on_hand: 0)
      end

      it { expect(subject).not_to be_available }
    end
  end

  describe 'reduce_count_on_hand_to_zero' do
    context 'when count_on_hand > 0' do
      before do
        subject.update_column('count_on_hand', 4)
        subject.reduce_count_on_hand_to_zero
      end

      it { expect(subject.count_on_hand).to eq(0) }
    end

    context 'when count_on_hand > 0' do
      before do
        subject.update_column('count_on_hand', -4)
        @count_on_hand = subject.count_on_hand
        subject.reduce_count_on_hand_to_zero
      end

      it { expect(subject.count_on_hand).to eq(@count_on_hand) }
    end
  end

  context 'adjust count_on_hand' do
    let!(:current_on_hand) { subject.count_on_hand }

    it 'is updated pessimistically' do
      copy = Spree::StockLevel.find(subject.id)

      subject.adjust_count_on_hand(5)
      expect(subject.count_on_hand).to eq(current_on_hand + 5)

      expect(copy.count_on_hand).to eq(current_on_hand)
      copy.adjust_count_on_hand(5)
      expect(copy.count_on_hand).to eq(current_on_hand + 10)
    end

    context 'item out of stock (by five items)' do
      context 'when stock received is insufficient to fulfill backorders' do
        let(:inventory_unit)       { double('InventoryUnit') }
        let(:inventory_unit_2)     { double('InventoryUnit2') }
        let(:split_inventory_unit) { double('SplitInventoryUnit') }

        before do
          allow(subject).to receive_messages(backordered_inventory_units: [inventory_unit, inventory_unit_2])
          allow(split_inventory_unit).to receive_messages(quantity: 3)
          allow(inventory_unit).to receive_messages(quantity: 4, split_inventory!: split_inventory_unit)
          allow(inventory_unit_2).to receive_messages(quantity: 1)
          subject.update_column(:count_on_hand, -5)
        end

        it 'splits inventory to fulfill partial backorder' do
          expect(inventory_unit_2).not_to receive(:split_inventory!)

          expect(split_inventory_unit).to receive(:fill_backorder!)
          expect(inventory_unit).not_to receive(:fill_backorder!)
          expect(inventory_unit_2).not_to receive(:fill_backorder!)

          subject.adjust_count_on_hand(3)
          expect(subject.count_on_hand).to eq(-2)
        end
      end
    end

    context 'item out of stock (by two items)' do
      let(:inventory_unit) { double('InventoryUnit') }
      let(:inventory_unit_2) { double('InventoryUnit2') }

      before do
        allow(subject).to receive_messages(backordered_inventory_units: [inventory_unit, inventory_unit_2])
        allow(inventory_unit).to receive_messages(quantity: 1)
        allow(inventory_unit_2).to receive_messages(quantity: 1)
        subject.update_column(:count_on_hand, -2)
      end

      # Regression test for #3755
      it 'processes existing backorders, even with negative stock' do
        expect(inventory_unit).to receive(:fill_backorder!)
        expect(inventory_unit_2).not_to receive(:fill_backorder!)
        subject.adjust_count_on_hand(1)
        expect(subject.count_on_hand).to eq(-1)
      end

      # Test for #3755. Only a dispatch may drive the shelf further below zero
      # now, so this says so at the call.
      it 'does not process backorders when stock is adjusted negatively' do
        expect(inventory_unit).not_to receive(:fill_backorder!)
        expect(inventory_unit_2).not_to receive(:fill_backorder!)
        subject.adjust_count_on_hand(-1, force: true)
        expect(subject.count_on_hand).to eq(-3)
      end

      context 'adds new items' do
        before { allow(subject).to receive_messages(backordered_inventory_units: [inventory_unit, inventory_unit_2]) }

        it 'fills existing backorders' do
          expect(inventory_unit).to receive(:fill_backorder!)
          expect(inventory_unit_2).to receive(:fill_backorder!)

          subject.adjust_count_on_hand(3)
          expect(subject.count_on_hand).to eq(1)
        end
      end
    end
  end

  context 'set count_on_hand' do
    let!(:current_on_hand) { subject.count_on_hand }

    it 'is updated pessimistically' do
      copy = Spree::StockLevel.find(subject.id)

      subject.set_count_on_hand(5)
      expect(subject.count_on_hand).to eq(5)

      expect(copy.count_on_hand).to eq(current_on_hand)
      copy.set_count_on_hand(10)
      expect(copy.count_on_hand).to eq(current_on_hand)
    end

    context 'item out of stock (by two items)' do
      let(:inventory_unit) { double('InventoryUnit') }
      let(:inventory_unit_2) { double('InventoryUnit2') }

      before { subject.set_count_on_hand(-2, force: true) }

      it "doesn't process backorders when stock drops further" do
        expect(subject).not_to receive(:backordered_inventory_units)

        subject.set_count_on_hand(-3, force: true)
      end

      context 'adds new items' do
        before do
          allow(subject).to receive_messages(backordered_inventory_units: [inventory_unit, inventory_unit_2])
          allow(inventory_unit).to receive_messages(quantity: 1)
          allow(inventory_unit_2).to receive_messages(quantity: 1)
        end

        it 'fills existing backorders' do
          expect(inventory_unit).to receive(:fill_backorder!)
          expect(inventory_unit_2).to receive(:fill_backorder!)

          subject.set_count_on_hand(1)
          expect(subject.count_on_hand).to eq(1)
        end
      end
    end
  end

  context 'with stock movements' do
    before { Spree::StockMovement.create(stock_level: subject, quantity: 1, kind: 'received') }

    it 'doesnt raise ReadOnlyRecord error' do
      expect { subject.destroy }.not_to raise_error
    end
  end

  context 'destroyed' do
    before { subject.destroy }

    it 'recreates stock item just fine' do
      expect do
        stock_location.stock_levels.create!(variant: subject.variant)
      end.not_to raise_error
    end

    it 'doesnt allow recreating more than one stock item at once' do
      stock_location.stock_levels.create!(variant: subject.variant)

      expect do
        stock_location.stock_levels.create!(variant: subject.variant)
      end.to raise_error(StandardError)
    end
  end

  describe '#after_save' do
    before do
      subject.variant.update_column(:updated_at, 1.day.ago)
    end

    context 'in_stock? changes' do
      it 'touches its variant' do
        expect do
          subject.adjust_count_on_hand(subject.count_on_hand * -1)
        end.to change { subject.variant.reload.updated_at }
      end
    end

    context 'in_stock? does not change' do
      it 'touches its variant' do
        expect do
          subject.adjust_count_on_hand((subject.count_on_hand * -1) + 1)
        end.to change { subject.variant.reload.updated_at }
      end
    end

    context 'when a new stock location is added' do
      it 'touches its variant' do
        expect do
          perform_enqueued_jobs do
            Spree::StockLocation.create!(
              name: 'Location 1',
              country_code: 'US',
              state_code: 'NY',
              active: true,
              backorderable_default: true,
              propagate_all_variants: true
            )
          end
        end.to change { subject.variant.reload.updated_at }
      end
    end
  end

  describe '#after_touch' do
    it 'touches its variant' do
      expect { travel(1.second) { subject.touch } }.to change { subject.variant.updated_at }
    end
  end

  # Regression test for #4651
  context 'variant' do
    it 'can be found even if the variant is deleted' do
      subject.variant.destroy
      expect(subject.reload.variant).not_to be_nil
    end
  end

  describe 'validations' do
    describe 'count_on_hand' do
      # How far below zero a level may go is decided by the movement kind
      # applying the change, not by the variant's backorder settings — an
      # oversell lives in allocated_count now, not in a negative shelf.
      shared_examples_for 'valid count_on_hand' do
        before { subject.save }

        it 'has no errors on count_on_hand' do
          expect(subject.errors[:count_on_hand]).to be_empty
        end
      end

      shared_examples_for 'not valid count_on_hand' do
        before { subject.save }

        it 'has an error on count_on_hand' do
          expect(subject.errors[:count_on_hand]).to include 'must be greater than or equal to 0'
        end
      end

      context 'when count_on_hand did not change' do
        it_behaves_like 'valid count_on_hand'
      end

      context 'when count_on_hand stays at or above zero' do
        before do
          subject.update_column(:count_on_hand, 3)
          subject.count_on_hand = 1
        end

        it_behaves_like 'valid count_on_hand'
      end

      context 'when count_on_hand rises while still negative' do
        before do
          subject.update_column(:count_on_hand, -3)
          subject.count_on_hand = -1
        end

        it_behaves_like 'valid count_on_hand'
      end

      context 'when count_on_hand is driven below zero' do
        before do
          subject.update_column(:count_on_hand, 3)
          subject.count_on_hand = -3
        end

        it_behaves_like 'not valid count_on_hand'

        context 'and the variant is backorderable' do
          before { subject.backorderable = true }

          it_behaves_like 'not valid count_on_hand'
        end

        context 'and the variant is a pre-order' do
          before { allow(subject.variant).to receive(:preorder?).and_return(true) }

          it_behaves_like 'not valid count_on_hand'
        end

        context 'and a dispatch is what is writing it' do
          it 'is let through' do
            subject.update_column(:count_on_hand, 3)

            subject.set_count_on_hand(-3, force: true)

            expect(subject.reload.count_on_hand).to eq(-3)
          end

          # The exemption belongs to the write that asked for it, not to the
          # record — the next save must be policed again.
          it 'does not outlive the call that asked for it' do
            subject.update_column(:count_on_hand, 3)
            subject.set_count_on_hand(-3, force: true)

            subject.count_on_hand = -4
            subject.save

            expect(subject.errors[:count_on_hand]).to include 'must be greater than or equal to 0'
          end
        end
      end
    end
  end

  describe 'filling backorders on restock' do
    # Splitting leaves `unit.quantity` holding the remainder, so subtracting it
    # instead of what was filled leaves budget over — and the next unit is then
    # filled from stock that has already been spoken for.
    it 'fills only as many units as arrived, across several backordered units' do
      order = spree_orders(:ready_to_ship)
      fulfillment = order.fulfillments.first
      variant = fulfillment.manifest.first.variant
      line_item = fulfillment.fulfillment_items.first.line_item

      fulfillment.fulfillment_items.first.update_columns(quantity: 7, status: 'backordered')
      fulfillment.fulfillment_items.create!(
        variant: variant, quantity: 4, status: 'backordered',
        order: order, line_item: line_item
      )

      level = fulfillment.stock_location.stock_level_or_create(variant)
      level.update_columns(count_on_hand: 0, allocated_count: 0)

      level.send(:process_backorders, 5)

      filled = fulfillment.fulfillment_items.reload.select(&:on_hand?).sum(&:quantity)
      expect(filled).to eq(5)
    end
  end

  describe 'allocation counters' do
    subject { spree_stock_levels(:shirt) }

    describe '#adjust_allocated_count' do
      it 'moves the promise in both directions' do
        subject.adjust_allocated_count(4)
        expect(subject.reload.allocated_count).to eq(4)

        subject.adjust_allocated_count(-3)
        expect(subject.reload.allocated_count).to eq(1)
      end

      # The counter write is bare SQL and runs no callbacks, so without a touch
      # a placement taking the last unit leaves the variant's cache keys and the
      # search index still advertising it.
      it 'touches the variant so its caches and search index follow' do
        subject.variant.update_column(:updated_at, 1.day.ago)

        expect { subject.adjust_allocated_count(1) }.to change { subject.variant.reload.updated_at }
      end
    end

    describe '#release_allocated_count' do
      it 'withdraws only what was promised' do
        subject.adjust_allocated_count(2)

        subject.release_allocated_count(5)

        expect(subject.reload.allocated_count).to eq(0)
      end

      # The cap is read from the counter the write then moves, so it only holds
      # if both happen as one step. Needs a database with real parallel
      # connections and row locking, and needs to run outside the test
      # transaction — a transaction never blocks on its own FOR UPDATE, so
      # threads sharing one connection interleave freely and prove nothing.
      context 'released concurrently', if: ENV['DB'] == 'postgres' do
        self.use_transactional_tests = false

        # Everything this context creates is COMMITTED, so whatever the after
        # hook misses stays in the worker database for every later example in
        # the run. Creating records quietly commits side rows (a tax
        # category, a delivery profile), and a leftover tax category is
        # poison: whatever takes TaxCategory.first in a later
        # tax example binds its rate to one category and its product to the
        # other — included_tax_total 0, in whatever file happens to run next.
        # Snapshot the side tables and delete exactly what this example added.
        before do
          @preexisting = {
            Spree::TaxCategory => Spree::TaxCategory.ids,
            Spree::DeliveryProfile => Spree::DeliveryProfile.ids,
            Spree::OptionType => Spree::OptionType.ids
          }
        end

        let!(:concurrent_level) do
          product = Spree::Product.create!(name: 'Concurrent', store: @default_store, prices: [{ currency: 'USD', amount: 19.99 }])
          location = Spree::StockLocation.create!(name: 'Concurrent', store: @default_store, propagate_all_variants: false)
          location.stock_level_or_create(product.default_variant)
        end

        after do
          location = concurrent_level.stock_location
          product = concurrent_level.variant.product
          Spree::StockMovement.where(stock_level_id: concurrent_level.id).delete_all
          location.really_destroy!
          product.really_destroy!
          @preexisting.each { |model, ids| model.where.not(id: ids).delete_all }
        end

        it 'never withdraws more promise than the level holds' do
          concurrent_level.adjust_allocated_count(5)

          4.times.map do
            Thread.new do
              ActiveRecord::Base.connection_pool.with_connection do
                Spree::StockLevel.find(concurrent_level.id).release_allocated_count(5)
              end
            end
          end.each(&:join)

          expect(concurrent_level.reload.allocated_count).to eq(0)
        end
      end
    end

    describe '#adjust_reserved_count and #adjust_incoming_count' do
      it 'move in both directions' do
        subject.adjust_reserved_count(4)
        subject.adjust_incoming_count(20)
        subject.adjust_reserved_count(-3)
        subject.adjust_incoming_count(-5)

        expect(subject.reload).to have_attributes(reserved_count: 1, incoming_count: 15)
      end

      # A recount may already have taken these units off; withdrawing them a
      # second time must not eat into what something else is holding.
      it 'never withdraw below zero' do
        subject.adjust_reserved_count(2)

        subject.adjust_reserved_count(-5)
        subject.adjust_incoming_count(-1)

        expect(subject.reload).to have_attributes(reserved_count: 0, incoming_count: 0)
      end

      it 'touch the variant so its caches and search index follow' do
        subject.variant.update_column(:updated_at, 1.day.ago)

        expect { subject.adjust_incoming_count(1) }.to change { subject.variant.reload.updated_at }
      end
    end

    describe '#purchasable_count and the filters built on it' do
      # The Inventory page's Available column and its In stock filter read the
      # same subtraction, one in Ruby and one in SQL. They have to agree.
      it 'is the shelf minus the promise minus the holds' do
        subject.update_columns(count_on_hand: 10, allocated_count: 4, reserved_count: 3)

        expect(subject.purchasable_count).to eq(3)
        expect(Spree::StockLevel.in_stock).to include(subject)
        expect(Spree::StockLevel.out_of_stock).not_to include(subject)
      end

      it 'counts a fully held shelf as out of stock' do
        subject.update_columns(count_on_hand: 5, allocated_count: 2, reserved_count: 3)

        expect(subject.purchasable_count).to eq(0)
        expect(Spree::StockLevel.out_of_stock).to include(subject)
        expect(Spree::StockLevel.in_stock).not_to include(subject)
      end

      it 'finds the levels with units on the way or held' do
        subject.update_columns(incoming_count: 4, reserved_count: 0)

        expect(Spree::StockLevel.with_incoming).to include(subject)
        expect(Spree::StockLevel.with_reserved).not_to include(subject)
      end
    end

    describe '.low_stock' do
      let!(:running_low) do
        spree_stock_levels(:shirt).tap { |l| l.update_columns(count_on_hand: 3) }
      end
      let!(:plenty) do
        spree_stock_levels(:cap).tap { |l| l.update_columns(count_on_hand: 50) }
      end
      let!(:gone) do
        spree_stock_levels(:mug).tap { |l| l.update_columns(count_on_hand: 0) }
      end

      it 'matches what is nearly gone, and excludes what is already gone' do
        expect(Spree::StockLevel.low_stock(5)).to include(running_low)
        expect(Spree::StockLevel.low_stock(5)).not_to include(plenty, gone)
      end

      # Same reading as the rest of the page: allocated units are spoken for.
      it 'measures what is left to sell, not what is on the shelf' do
        plenty.update_columns(allocated_count: 48)

        expect(Spree::StockLevel.low_stock(5)).to include(plenty)
      end

      it 'matches nothing when the threshold turns the warning off' do
        expect(Spree::StockLevel.low_stock(0)).to be_empty
      end

      it 'falls back to the current store threshold when none is given' do
        stub_store_preferences(Spree::Current.store, low_stock_threshold: 2)

        expect(Spree::StockLevel.low_stock).not_to include(running_low)
      end
    end

    describe '.out_of_stock_overall and .low_stock_overall' do
      let(:variant) { spree_variants(:lamp) }
      let(:warehouse) do
        Spree::StockLocation.create!(
          name: 'Location 2',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )
      end
      let(:shop) do
        Spree::StockLocation.create!(
          name: 'Location 3',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )
      end
      let!(:stocked) { warehouse.stock_level_or_create(variant).tap { |l| l.update_columns(count_on_hand: 40) } }
      let!(:empty_shelf) { shop.stock_level_or_create(variant).tap { |l| l.update_columns(count_on_hand: 0) } }

      before { variant.stock_levels.where.not(id: [stocked.id, empty_shelf.id]).delete_all }

      it 'does not call a variant out of stock while another location can sell it' do
        expect(Spree::StockLevel.out_of_stock).to include(empty_shelf)
        expect(Spree::StockLevel.out_of_stock_overall).not_to include(empty_shelf, stocked)
      end

      it 'matches every level of a variant once its total runs out' do
        stocked.update_columns(count_on_hand: 4, allocated_count: 4)

        expect(Spree::StockLevel.out_of_stock_overall).to include(stocked, empty_shelf)
      end

      it 'reads low stock from the total, not one shelf' do
        stocked.update_columns(count_on_hand: 3)
        empty_shelf.update_columns(count_on_hand: 1)

        expect(Spree::StockLevel.low_stock_overall(5)).to include(stocked, empty_shelf)
        expect(Spree::StockLevel.low_stock_overall(3)).to be_empty
      end

      it 'ignores a location that is not active' do
        stocked.update_columns(count_on_hand: 0)
        empty_shelf.update_columns(count_on_hand: 2)
        shop.update_columns(active: false)

        expect(Spree::StockLevel.out_of_stock_overall).to include(stocked)
      end

      it 'never matches a variant that does not track inventory' do
        stocked.update_columns(count_on_hand: 0)
        variant.update_columns(track_inventory: false)

        expect(Spree::StockLevel.out_of_stock_overall).not_to include(stocked, empty_shelf)
      end

      it 'sums over every location even when the list is narrowed to one' do
        expect(Spree::StockLevel.where(stock_location_id: shop.id).with_stock_status('out_of_stock_overall')).to be_empty
      end
    end

    # The Inventory page asks one question with several answers — "out of
    # stock, or already on its way?" — so the states are OR-ed rather than
    # combined into an impossible AND.
    describe '.with_stock_status' do
      let!(:sellable) do
        spree_stock_levels(:shirt).tap { |l| l.update_columns(count_on_hand: 5) }
      end
      let!(:awaited) do
        spree_stock_levels(:cap).tap { |l| l.update_columns(count_on_hand: 0, incoming_count: 9) }
      end

      it 'matches any of the states named' do
        expect(Spree::StockLevel.with_stock_status(%w[out_of_stock with_incoming])).to include(awaited)
        expect(Spree::StockLevel.with_stock_status(%w[out_of_stock with_incoming])).not_to include(sellable)
        expect(Spree::StockLevel.with_stock_status(%w[in_stock with_incoming])).to include(sellable, awaited)
      end

      # The home screen's low stock counter links to this filter, and the two
      # states never overlap: five units against the default threshold is low,
      # nothing left is out.
      it 'answers low stock, separately from out of stock' do
        expect(Spree::StockLevel.with_stock_status(%w[low_stock])).to include(sellable)
        expect(Spree::StockLevel.with_stock_status(%w[low_stock])).not_to include(awaited)
      end

      it 'constrains nothing when nothing is named' do
        expect(Spree::StockLevel.with_stock_status([])).to include(sellable, awaited)
      end

      # A stale bookmark should show a list, not an error — and nothing a
      # request names may reach a method that is not on the allowlist.
      it 'ignores a name it does not know' do
        expect(Spree::StockLevel.with_stock_status(%w[destroy_all])).to include(sellable, awaited)
      end
    end

    describe '#available_count' do
      it 'is the shelf minus the promise' do
        subject.update_columns(count_on_hand: 10, allocated_count: 4)

        expect(subject.available_count).to eq(6)
      end
    end

    describe '#in_stock?' do
      it 'is false once every unit is promised' do
        subject.update_columns(count_on_hand: 2, allocated_count: 2)

        expect(subject).not_to be_in_stock
      end

      it 'is true while unpromised units remain' do
        subject.update_columns(count_on_hand: 2, allocated_count: 1)

        expect(subject).to be_in_stock
      end
    end
  end

  describe 'scopes' do
    context '.with_active_stock_location' do
      let(:stock_levels_with_active_location) { Spree::StockLevel.with_active_stock_location }

      context 'when stock location is active' do
        before { stock_location.update_column(:active, true) }

        it { expect(stock_levels_with_active_location).to include(subject) }
      end

      context 'when stock location is inactive' do
        before { stock_location.update_column(:active, false) }

        it { expect(stock_levels_with_active_location).not_to include(subject) }
      end
    end

    describe '.for_store' do
      let(:store) { @default_store }
      let(:other_store) { spree_stores(:other) }
      let(:product_in_store) { spree_products(:shirt) }
      let(:product_in_other_store) { spree_products(:elsewhere) }

      let!(:in_store_item) do
        stock_location.stock_levels.create!(variant: product_in_store.default_variant)
      end
      let!(:other_store_item) do
        stock_location.stock_levels.create!(variant: product_in_other_store.default_variant)
      end

      it 'returns stock items for variants of products owned by the store' do
        expect(described_class.for_store(store)).to include(in_store_item)
      end

      it 'excludes stock items for products owned by another store' do
        expect(described_class.for_store(store)).not_to include(other_store_item)
      end
    end
  end
end
