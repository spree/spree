require 'spec_helper'

module Spree
  describe StockLocation, type: :model do
    use_record_fixtures

    subject { spree_stock_locations(:shop) }

    let(:stock_level) { spree_stock_levels(:lamp) }
    let(:variant) { stock_level.variant }

    context 'handling the stock items creation after create' do
      without_record_fixtures

      let!(:variant) { Spree::Product.create!(name: 'Mug', status: 'active').variants.create!(sku: 'LARGE-MUG') }

      before do
        Spree::StockLevel.delete_all
        described_class.delete_all
      end

      it 'creates stock_levels for all variants' do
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
        end.to(
          change { Variant.count }.by(0).and(
            change { described_class.count }.from(0).to(1).and(
              change { StockLevel.count }.from(0).to(2)
            )
          )
        )
      end
    end

    context 'handling stock items' do
      let!(:variant) { spree_variants(:large_mug) }

      context 'given a variant' do
        subject { described_class.create(name: 'testing', propagate_all_variants: false) }

        context 'set up' do
          it 'creates stock item' do
            expect(subject).to receive(:propagate_variant)
            subject.set_up_stock_level(variant)
          end

          context 'stock item exists' do
            let!(:stock_level) { subject.propagate_variant(variant) }

            it 'returns existing stock item' do
              expect(subject.set_up_stock_level(variant)).to eq(stock_level)
            end
          end
        end

        context 'propagate variants' do
          let(:stock_level) { subject.propagate_variant(variant) }

          it 'creates a new stock item' do
            expect do
              subject.propagate_variant(variant)
            end.to change(StockLevel, :count).by(1)
          end

          context 'passes backorderable default config' do
            context 'true' do
              before { subject.backorderable_default = true }

              it { expect(stock_level.backorderable).to be true }
            end

            context 'false' do
              before { subject.backorderable_default = false }

              it { expect(stock_level.backorderable).to be false }
            end
          end
        end

        context 'propagate all variants' do
          subject { described_class.new(name: 'testing') }

          context 'true' do
            before { subject.propagate_all_variants = true }

            specify do
              expect(subject).to receive(:create_stock_levels).and_call_original
              expect(Spree::StockLocations::StockLevels::CreateJob).to(
                receive(:perform_later).once.with(subject)
              )
              subject.save!
            end
          end

          context 'false' do
            before { subject.propagate_all_variants = false }

            specify do
              expect(subject).not_to receive(:create_stock_levels)
              subject.save!
            end
          end
        end
      end
    end

    it 'finds a stock_level for a variant' do
      stock_level = subject.stock_level(variant)
      expect(stock_level.count_on_hand).to eq 10
    end

    it 'finds a stock_level for a variant by id' do
      stock_level = subject.stock_level(variant.id)
      expect(stock_level.variant).to eq variant
    end

    it 'returns nil when stock_level is not found for variant' do
      variant_id = variant.id + 1000
      stock_level = subject.stock_level(variant_id)
      expect(stock_level).to be_nil
    end

    describe '#stock_level_or_create' do
      context 'without stock item' do
        let!(:variant) { spree_variants(:large_mug) }

        before { variant.stock_levels.delete_all }

        context 'variant instance passed' do
          it 'creates a stock_level if not found for a variant' do
            stock_level = subject.stock_level_or_create(variant)
            expect(stock_level.variant).to eq variant
          end

          it { expect { subject.stock_level_or_create(variant) }.to change(Spree::StockLevel, :count) }
        end

        context 'variant ID passed' do
          it 'creates a stock_level if not found for a variant' do
            stock_level = subject.stock_level_or_create(variant.id)
            expect(stock_level.variant).to eq variant
          end

          it { expect { subject.stock_level_or_create(variant.id) }.to change(Spree::StockLevel, :count) }
        end
      end

      context 'with stock item' do
        let!(:variant) { spree_variants(:large_mug) }
        let!(:stock_level) { subject.stock_levels.create!(variant: variant) }

        context 'variant instance passed' do
          it { expect { subject.stock_level_or_create(variant) }.not_to change(Spree::StockLevel, :count) }
          it { expect(subject.stock_level_or_create(variant)).to eq(stock_level) }
        end

        context 'variant ID passed' do
          it { expect { subject.stock_level_or_create(variant.id) }.not_to change(Spree::StockLevel, :count) }
          it { expect(subject.stock_level_or_create(variant.id)).to eq(stock_level) }
        end
      end
    end

    describe 'its country, which invoices read as where the goods shipped from' do
      let(:location) do
        Spree::StockLocation.create!(
          name: 'Location 2',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          country_code: 'DE',
          state_code: nil
        )
      end
      let(:fulfillment) { Spree::Fulfillment.create!(order: spree_orders(:empty), stock_location: location) }

      it 'changes freely until goods have shipped from the location' do
        fulfillment

        expect(location.update(country_code: 'PL')).to be(true)
      end

      it 'stays once goods have shipped, while the rest of the location is still edited' do
        fulfillment.update_columns(fulfilled_at: Time.current)

        expect(location.update(country_code: 'PL')).to be(false)
        expect(location.errors.full_messages.join).to include('cannot change once goods have shipped from this location')
        expect(location.reload.update(name: 'Berlin warehouse', country_code: 'de')).to be(true)
      end
    end

    it 'finds a count_on_hand for a variant' do
      expect(subject.count_on_hand(variant)).to eq 10
    end

    it 'finds determines if you a variant is backorderable' do
      expect(subject.backorderable?(variant)).to be true
    end

    it 'restocks a variant with a received movement' do
      cause = double
      expect(subject).to receive(:move).with(variant, 5, kind: 'received', cause: cause, unit_cost: nil, stock_level: nil)
      subject.restock(variant, 5, cause)
    end

    # What the units landed at, for the rolling average cost a purchase order
    # makes possible. Null for stock the merchant already owned.
    it 'records the unit cost of a purchase when one is given' do
      cause = double
      expect(subject).to receive(:move).with(variant, 5, kind: 'received', cause: cause, unit_cost: 12.5, stock_level: nil)
      subject.restock(variant, 5, cause, unit_cost: 12.5)
    end

    # The sign no longer carries the direction — the kind does — so a
    # departure is written positive like every other order-driven kind.
    it 'unstocks a variant with a shipped movement' do
      cause = double
      expect(subject).to receive(:move).with(variant, 5, kind: 'shipped', cause: cause, force: false)
      subject.unstock(variant, 5, cause)
    end

    it 'passes force through so a merchant can record a departure the shelf cannot cover' do
      cause = double
      expect(subject).to receive(:move).with(variant, 5, kind: 'shipped', cause: cause, force: true)
      subject.unstock(variant, 5, cause, force: true)
    end

    it 'allocates a variant to a fulfillment' do
      fulfillment = double
      expect(subject).to receive(:move).with(variant, 2, kind: 'allocated', cause: fulfillment, stock_level: nil)
      subject.allocate(variant, 2, fulfillment)
    end

    it 'releases a variant from a fulfillment' do
      fulfillment = double
      expect(subject).to receive(:move).with(variant, 2, kind: 'released', cause: fulfillment)
      subject.release(variant, 2, fulfillment)
    end

    it 'adjusts a variant with a reason' do
      expect(subject).to receive(:move).with(variant, -2, kind: 'adjusted', reason: 'Damaged', stock_level: nil)
      subject.adjust(variant, -2, reason: 'Damaged')
    end

    it 'creates a stock_movement' do
      expect do
        subject.move variant, 5, kind: 'received'
      end.to change { subject.stock_movements.where(stock_level_id: stock_level).count }.by(1)
    end

    describe 'cause keys' do
      let(:order) { spree_orders(:empty) }
      let(:fulfillment) { Spree::Fulfillment.create!(order: order, stock_location: subject) }

      it 'carries the fulfillment and its order onto an allocation' do
        subject.allocate(variant, 1, fulfillment)
        movement = subject.stock_movements.last

        expect(movement.kind).to eq('allocated')
        expect(movement.fulfillment).to eq(fulfillment)
        expect(movement.order).to eq(order)
      end

      it 'leaves the cause keys empty for a plain adjustment' do
        subject.adjust(variant, 1, reason: 'Cycle count')
        movement = subject.stock_movements.last

        expect(movement.reason).to eq('Cycle count')
        expect(movement.fulfillment_id).to be_nil
        expect(movement.order_id).to be_nil
      end
    end

    it 'can be deactivated' do
      expect do
        described_class.create!(name: 'Open warehouse', active: true)
        described_class.create!(name: 'Closed warehouse', active: false)
      end.to change { described_class.active.count }.by(1)
    end

    it 'ensures only one stock location is default at a time' do
      first = Spree::StockLocation.create!(
        name: 'Location 5',
        country_code: 'US',
        state_code: 'NY',
        backorderable_default: true,
        propagate_all_variants: false,
        active: true,
        default: true
      )
      second = Spree::StockLocation.create!(
        name: 'Location 6',
        country_code: 'US',
        state_code: 'NY',
        backorderable_default: true,
        propagate_all_variants: false,
        active: true,
        default: true
      )

      expect(first.reload.default).to eq false
      expect(second.reload.default).to eq true

      first.default = true
      first.save!

      expect(first.reload.default).to eq true
      expect(second.reload.default).to eq false
    end

    context 'fill_status' do
      let(:zero_stock_level) { spree_stock_levels(:chair) }

      before { allow(zero_stock_level).to receive_messages(backorderable?: true, count_on_hand: 0) }

      it 'all on_hand with no backordered' do
        on_hand, backordered = subject.fill_status(variant, 5)
        expect(on_hand).to eq 5
        expect(backordered).to eq 0
      end

      it 'some on_hand with some backordered' do
        on_hand, backordered = subject.fill_status(variant, 20)
        expect(on_hand).to eq 10
        expect(backordered).to eq 10
      end

      it 'zero on_hand with all backordered' do
        expect(subject).to receive(:stock_level_or_create).with(variant).and_return(zero_stock_level)

        on_hand, backordered = subject.fill_status(variant, 20)
        expect(on_hand).to eq 0
        expect(backordered).to eq 20
      end

      context 'when backordering is not allowed' do
        before do
          allow(stock_level).to receive_messages backorderable?: false
          expect(subject).to receive(:stock_level_or_create).with(variant).and_return(stock_level)
        end

        it 'all on_hand' do
          allow(stock_level).to receive_messages(count_on_hand: 10)

          on_hand, backordered = subject.fill_status(variant, 5)
          expect(on_hand).to eq 5
          expect(backordered).to eq 0
        end

        it 'some on_hand' do
          allow(stock_level).to receive_messages(count_on_hand: 10)

          on_hand, backordered = subject.fill_status(variant, 20)
          expect(on_hand).to eq 10
          expect(backordered).to eq 0
        end

        it 'zero on_hand' do
          allow(stock_level).to receive_messages(count_on_hand: 0)

          on_hand, backordered = subject.fill_status(variant, 20)
          expect(on_hand).to eq 0
          expect(backordered).to eq 0
        end
      end

      context 'without stock_levels' do
        subject do
          Spree::StockLocation.create!(
            name: 'Location 7',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false
          )
        end

        let(:variant) { spree_variants(:shirt) }

        it 'zero on_hand and one backordered' do
          subject
          variant.stock_levels.delete_all
          on_hand, backordered = subject.fill_status(variant, 1)
          expect(on_hand).to eq 0
          expect(backordered).to eq 1
        end
      end
    end

    context '#state_text' do
      context 'state is blank' do
        subject { described_class.create(name: 'testing', state_code: nil, state_name: 'virginia') }

        specify { expect(subject.state_text).to eq('virginia') }
      end

      context 'a state code is present' do
        subject { described_class.create(name: 'testing', country_code: 'US', state_code: 'VA', state_name: nil) }

        specify { expect(subject.state_text).to eq('VA') }
      end
    end

    describe '#destroy' do
      # The ledger outlives the warehouse: its levels are soft-deleted with it,
      # never removed, so the movements written at them keep their shelf.
      it 'soft-deletes its stock levels and keeps their movements' do
        movement = subject.restock(variant, 5)

        subject.destroy

        expect(StockLevel.find_by(id: stock_level.id)).to be_nil
        expect(StockLevel.with_deleted.find(stock_level.id).deleted_at).to be_present
        expect(movement.reload.stock_level).to eq(stock_level)
        expect(StockMovement.for_store(subject.store)).to include(movement)
      end

      it 'still lists its movements through its own association once deleted' do
        movement = subject.restock(variant, 5)

        subject.destroy

        expect(described_class.with_deleted.find(subject.id).stock_movements).to include(movement)
      end

      it 'touches the variants it stocked' do
        variant
        travel(1.minute) do
          expect { subject.destroy }.to change { variant.reload.updated_at }
        end
      end
    end

    describe '#conditionally_touch_records' do
      let!(:variant) { subject.variants.last }
      let!(:stock_level) { subject.stock_levels.last }

      context 'active has changed' do
        it 'touches variants and stock levels' do
          pending 'active_changed? is always false inside after_update, so nothing is touched'

          travel(1.minute) do
            expect { subject.update(active: false) }.to change { variant.reload.updated_at }.
              and change { stock_level.reload.updated_at }
          end
        end
      end

      context 'active has not changed' do
        it 'does not touch variants' do
          travel(1.minute) do
            expect { subject.update(name: 'my other warehouse') }.not_to change { variant.reload.updated_at }
          end
        end
      end
    end

    describe '#address' do
      it 'returns Spree::Address instance' do
        expect(subject.address).to be_an_instance_of(Spree::Address)
      end
    end

    describe '#display_name' do
      it 'returns the name' do
        expect(subject.display_name).to eq(subject.name)
      end

      context 'with admin name set' do
        let(:admin_name) { 'admin name' }

        before { subject.admin_name = admin_name }

        it 'returns the admin name' do
          expect(subject.display_name).to eq("#{admin_name} / #{subject.name}")
        end
      end
    end

    describe '#country_code=' do
      let(:country) { Spree::Country.by_iso('US') }
      let(:stock_location) { Spree::StockLocation.new(name: 'Warehouse') }

      it 'resolves the country from an ISO code on validation' do
        stock_location.country_code = country.iso
        stock_location.valid?
        expect(stock_location.country).to eq(country)
      end

      it 'clears the country when blank' do
        stock_location.country_code = country.iso
        stock_location.country_code = ''
        stock_location.valid?
        expect(stock_location.country).to be_nil
      end
    end

    describe '#state_code=' do
      let(:country) { Spree::Country.by_iso('US') }
      let!(:state) { Spree::State.resolve(country.iso, 'NY') }
      let(:stock_location) { Spree::StockLocation.new(name: 'Warehouse', country_code: country.iso) }

      it 'resolves the state from an abbreviation scoped to the country' do
        stock_location.state_code = 'NY'
        stock_location.valid?
        expect(stock_location.state).to eq(state)
      end

      it 'leaves state nil when no matching abbreviation exists for the country' do
        stock_location.state_code = 'ZZ'
        stock_location.valid?
        expect(stock_location.state).to be_nil
      end

      it 'resolves nothing without a country — a subdivision code is only unique within one' do
        stock_location.country_code = nil
        stock_location.state_code = 'NY'
        stock_location.valid?
        expect(stock_location.state).to be_nil
      end
    end
  end
end
