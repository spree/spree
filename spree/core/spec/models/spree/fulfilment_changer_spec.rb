require 'spec_helper'

describe Spree::FulfillmentChanger do
  use_record_fixtures

  subject { shipment_splitter.run! }

  let(:variant) { spree_variants(:placed_goods) }

  # The placed fixture order: its own line at the given quantity, and one more
  # line per other variant, all in one fulfillment.
  def placed_order(quantity, *other_variants)
    [spree_line_items(:placed), spree_fulfillment_items(:placed)].each { |record| record.update_columns(quantity: quantity) }
    order = spree_orders(:placed)
    # A line added to a placed order is packed into its fulfillment by itself.
    other_variants.each { |other| order.line_items.create!(variant: other, quantity: quantity, price: 10) }
    order.reload
  end

  let(:order) do
    placed_order(current_shipment_inventory_unit_count)
  end

  let(:current_shipment) { order.fulfillments.first }
  let(:desired_shipment) { order.shipments.create(stock_location: desired_stock_location) }
  let(:desired_stock_location) { current_shipment.stock_location }

  let(:shipment_splitter) do
    described_class.new(
      current_stock_location: current_shipment.stock_location,
      desired_stock_location: desired_shipment.stock_location,
      current_shipment: current_shipment,
      desired_shipment: desired_shipment,
      variant: variant,
      quantity: quantity
    )
  end

  before do
    order && desired_shipment
    variant.stock_levels.first.update_column(:count_on_hand, 100)
    # Placement promises each fulfillment's units. A transfer moves that
    # promise between fulfillments; the goods stay where they are.
    current_shipment.stock_location.allocate(variant, current_shipment_inventory_unit_count, current_shipment)
  end

  context 'when the order has multiple line items' do
    let(:current_shipment_inventory_unit_count) { 3 }
    let(:second_variant) { spree_variants(:large_hoodie) }
    let(:third_variant) { spree_variants(:large_jacket) }
    let(:quantity) { 3 }

    let(:order) { placed_order(current_shipment_inventory_unit_count, second_variant, third_variant) }

    it 'can move more than one variant to the desired shipment' do
      described_class.new(
        current_stock_location: current_shipment.stock_location,
        desired_stock_location: desired_shipment.stock_location,
        current_shipment: current_shipment,
        desired_shipment: desired_shipment,
        variant: variant,
        quantity: quantity
      ).run!
      expect(desired_shipment.inventory_units.count).to eq 1
      described_class.new(
        current_stock_location: current_shipment.stock_location,
        desired_stock_location: desired_shipment.stock_location,
        current_shipment: current_shipment,
        desired_shipment: desired_shipment,
        variant: second_variant,
        quantity: quantity
      ).run!
      expect(current_shipment.inventory_units.count).to eq 1
      expect(desired_shipment.inventory_units.count).to eq 2
    end
  end

  context 'when the current shipment has enough inventory units' do
    let(:current_shipment_inventory_unit_count) { 3 }
    let(:quantity) { 1 }

    it 'adds the desired inventory units to the desired shipment' do
      expect { subject }.to change { desired_shipment.inventory_units.sum(:quantity) }.by(quantity)
    end

    it 'removes the desired inventory units from the current shipment' do
      expect { subject }.to change { current_shipment.inventory_units.sum(:quantity) }.by(-quantity)
    end

    it 'recalculates shipping costs for the current shipment' do
      expect(current_shipment).to receive(:refresh_rates)
      subject
    end

    it 'recalculates shipping costs for the new shipment' do
      expect(desired_shipment).to receive(:refresh_rates)
      subject
    end

    context 'when transferring to another stock location' do
      let(:desired_stock_location) do
        Spree::StockLocation.create!(
          name: 'Location 1',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false
        )
      end
      let!(:stock_level) { desired_stock_location.stock_level_or_create(variant) }

      before do
        # update_column rather than a movement: these scenarios describe a
        # shelf that is already in a given state, including below zero, which
        # only a departure may now write.
        stock_level.update_column(:count_on_hand, desired_count_on_hand)
        stock_level.update(backorderable: false)
      end

      context 'when the other stock location has enough stock' do
        let(:desired_count_on_hand) { 2 }

        it 'is marked as a successful transfer' do
          expect(subject).to be true
        end

        it 'releases the promise at the original stock location' do
          expect { subject }.
            to change { current_shipment.stock_location.stock_level(variant).allocated_count }.by(-quantity)
        end

        it 'allocates at the desired stock location' do
          expect { subject }.
            to change { desired_shipment.stock_location.stock_level(variant).allocated_count }.by(quantity)
        end

        it 'leaves both shelves alone' do
          expect { subject }.
            not_to change { current_shipment.stock_location.count_on_hand(variant) }
        end

        context 'when the order is not completed' do
          before do
            allow_any_instance_of(order.class).to receive(:completed?).and_return(false)
          end

          it 'does not stock the current stock location back up' do
            expect { subject }.not_to change { current_shipment.stock_location.count_on_hand(variant) }
          end

          it 'does not unstock the desired location' do
            expect { subject }.not_to change { stock_level.reload.count_on_hand }
          end
        end
      end

      context 'when the desired stock location can only partially fulfil the quantity' do
        let(:current_shipment_inventory_unit_count) { 10 }
        let(:quantity) { 7 }
        let(:desired_count_on_hand) { 5 }

        before do
          stock_level.update(backorderable: true)
        end

        it 'releases seven at the original stock location' do
          expect { subject }.
            to change { current_shipment.stock_location.stock_level(variant).allocated_count }.by(-7)
        end

        it 'allocates seven at the desired stock location' do
          expect { subject }.
            to change { desired_shipment.stock_location.stock_level(variant).allocated_count }.by(7)
        end

        it 'creates a shipment with the correct number of on hand and backordered units' do
          subject
          expect(desired_shipment.inventory_units.on_hand.sum(:quantity)).to eq(5)
          expect(desired_shipment.inventory_units.backordered.sum(:quantity)).to eq(2)
        end

        context 'when the desired stock location already has a backordered units' do
          let(:desired_count_on_hand) { -1 }

          it 'creates a shipment with the correct number of on hand and backordered units' do
            subject
            expect(desired_shipment.inventory_units.on_hand.sum(:quantity)).to eq(0)
            expect(desired_shipment.inventory_units.backordered.sum(:quantity)).to eq(7)
          end
        end

        context 'when the original shipment has on hand and backordered units' do
          before do
            expect_any_instance_of(described_class).to receive(:handle_stock_counts?).at_least(:once).and_return(false)
            backordered_unit = current_shipment.inventory_units.on_hand.first.dup
            backordered_unit.update(state: :backordered, quantity: 5)
          end

          it 'removes the backordered item first' do
            expect(current_shipment.inventory_units.backordered.sum(:quantity)).to eq(5)
            subject
            expect(current_shipment.inventory_units.backordered).not_to be_present
            expect(current_shipment.inventory_units.on_hand.sum(:quantity)).to eq(8)
          end

          context 'more than one backordered unit' do
            before do
              current_shipment.inventory_units.on_hand.first.update!(quantity: 1)
              new_unit = current_shipment.inventory_units.on_hand.first.dup
              new_unit.update!(quantity: 5)
            end

            it 'reduces the backordered items first' do
              expect(current_shipment.inventory_units.on_hand.count).to eq(2)
              expect(current_shipment.inventory_units.on_hand.sum(:quantity)).to eq(6)
              expect(current_shipment.inventory_units.backordered.count).to eq(1)
              expect(current_shipment.inventory_units.backordered.sum(:quantity)).to eq(5)
              subject
              expect(current_shipment.inventory_units.backordered).not_to be_present
              expect(current_shipment.inventory_units.on_hand.sum(:quantity)).to eq(4)
            end
          end

          context 'more than one on_hand unit' do
            before do
              backordered_unit = current_shipment.inventory_units.backordered.first.dup
              backordered_unit.update!(quantity: 4)
            end

            it 'reduces the backordered items first' do
              expect(current_shipment.inventory_units.backordered.count).to eq(2)
              expect(current_shipment.inventory_units.backordered.sum(:quantity)).to eq(9)
              subject
              expect(current_shipment.inventory_units.backordered.count).to eq(1)
              expect(current_shipment.inventory_units.backordered.sum(:quantity)).to eq(2)
              expect(current_shipment.inventory_units.on_hand.sum(:quantity)).to eq(10)
            end
          end
        end

        context 'when the original shipment had some backordered units' do
          let(:current_stock_level) { current_shipment.stock_location.stock_level_or_create(variant) }
          let(:desired_stock_level) { desired_shipment.stock_location.stock_levels.find_by(variant: variant) }
          let(:backordered_units)  { 6 }

          before do
            current_shipment.inventory_units.limit(backordered_units).update_all(status: :backordered)
            current_stock_level.update_column(:count_on_hand, -backordered_units)
          end

          it 'releases seven at the original stock location' do
            expect { subject }.to change { current_stock_level.reload.allocated_count }.by(-7)
          end

          it 'allocates seven at the desired stock location' do
            expect { subject }.to change { desired_stock_level.reload.allocated_count }.by(7)
          end

          it 'leaves the original shelf where it was' do
            expect { subject }.not_to change { current_stock_level.reload.count_on_hand }
          end

          it 'creates a shipment with the correct number of on hand and backordered units' do
            subject
            expect(desired_shipment.inventory_units.on_hand.sum(:quantity)).to eq(5)
            expect(desired_shipment.inventory_units.backordered.sum(:quantity)).to eq(2)
          end
        end
      end

      context 'when the other stock location does not have enough stock' do
        let(:desired_count_on_hand) { 0 }

        it 'is not successful' do
          expect(subject).to be false
        end

        it 'has an activemodel error hash' do
          subject
          expect(shipment_splitter.errors.messages).to eq(desired_shipment: ['has not enough stock in desired stock location'])
        end
      end
    end

    context 'when the quantity to transfer is not positive' do
      let(:quantity) { 0 }

      it 'is not successful' do
        expect(subject).to be false
      end

      it 'has an activemodel error hash' do
        subject
        expect(shipment_splitter.errors.messages).to eq(quantity: ['must be greater than 0'])
      end
    end

    context 'when the desired shipment is identical to the current shipment' do
      let(:desired_shipment) { current_shipment }

      it 'is not successful' do
        expect(subject).to be false
      end

      it 'has an activemodel error hash' do
        subject
        expect(shipment_splitter.errors.messages).to eq(desired_shipment: ['can not be same as current shipment'])
      end
    end

    context 'when the desired shipment has no stock location' do
      let(:desired_stock_location) { nil }

      it 'is not successful' do
        expect(subject).to be false
      end

      it 'has an activemodel error hash' do
        subject
        expect(shipment_splitter.errors.messages).to eq(desired_stock_location: ["can't be blank"])
      end
    end

    context 'when the current shipment has been shipped already' do
      let(:order) do
        placed_order(current_shipment_inventory_unit_count).tap do |order|
          order.fulfillments.each do |fulfillment|
            fulfillment.fulfillment_items.update_all(status: 'shipped')
            fulfillment.update_columns(status: 'fulfilled')
          end
        end
      end

      it 'is not successful' do
        expect(subject).to be false
      end

      it 'has an activemodel error hash' do
        subject
        expect(shipment_splitter.errors.messages).to eq(current_shipment: ['has already been shipped'])
      end
    end
  end

  context 'when the current shipment has not enough inventory units' do
    let(:current_shipment_inventory_unit_count) { 3 }
    let(:quantity) { 5 }

    it 'is not successful' do
      expect(subject).to be false
    end

    it 'has an activemodel error hash' do
      subject
      expect(shipment_splitter.errors.messages).to eq(quantity: ['is more than the 3 units of this variant the fulfillment holds'])
    end

    it 'moves nothing' do
      expect { subject }.not_to change { current_shipment.inventory_units.sum(:quantity) }
    end
  end

  # Units of other variants in the same fulfillment never count towards what
  # can move (V-3870).
  context 'when the current shipment holds several variants' do
    let(:current_shipment_inventory_unit_count) { 1 }
    let(:second_variant) { spree_variants(:large_hoodie) }
    let(:desired_shipment) { order.shipments.build(stock_location: current_shipment.stock_location) }

    let(:order) { placed_order(1, second_variant) }

    context 'when the quantity is more than the fulfillment holds of the variant' do
      let(:quantity) { 2 }

      it 'is not successful and moves nothing' do
        expect { expect(subject).to be false }.not_to change { Spree::FulfillmentItem.where(order: order).sum(:quantity) }
        expect(shipment_splitter.errors.messages).to eq(quantity: ['is more than the 1 unit of this variant the fulfillment holds'])
        expect(Spree::Fulfillment.where(order: order).count).to eq(1)
      end
    end

    context 'when the quantity is what the fulfillment holds of the variant' do
      let(:quantity) { 1 }

      it 'moves only units of the requested variant' do
        expect(subject).to be true

        expect(desired_shipment.fulfillment_items.pluck(:variant_id, :quantity)).to eq([[variant.id, 1]])
        expect(current_shipment.reload.fulfillment_items.pluck(:variant_id, :quantity)).to eq([[second_variant.id, 1]])
      end
    end

    context 'when the fulfillment no longer holds the variant' do
      let(:quantity) { 1 }

      before do
        elsewhere = order.fulfillments.create!(stock_location: current_shipment.stock_location)
        current_shipment.fulfillment_items.where(variant: variant).update_all(fulfillment_id: elsewhere.id)
      end

      it 'is not successful' do
        expect(subject).to be false
        expect(shipment_splitter.errors.messages).to eq(variant: ['is not in this fulfillment'])
      end
    end
  end

  # A replacement unit sent for an exchange stays a replacement wherever it
  # moves, and each unit keeps its own line item.
  context 'when the variant is held by an original and a replacement unit' do
    let(:current_shipment_inventory_unit_count) { 3 }
    let(:quantity) { 2 }

    before do
      unit = current_shipment.fulfillment_items.first
      unit.update!(quantity: 1)
      unit.dup.update!(quantity: 2, replacement: true)
    end

    it 'moves each unit with its own flags' do
      expect(subject).to be true

      expect(desired_shipment.fulfillment_items.pluck(:replacement, :line_item_id, :quantity)).
        to contain_exactly([true, order.line_items.first.id, 1], [false, order.line_items.first.id, 1])
      expect(current_shipment.reload.fulfillment_items.pluck(:replacement, :quantity)).to eq([[true, 1]])
    end
  end

  context 'when the current shipment is emptied out by the transfer' do
    let(:current_shipment_inventory_unit_count) { 30 }
    let(:quantity) { 30 }

    it 'adds the desired inventory units to the desired shipment' do
      expect { subject }.to change { desired_shipment.inventory_units.sum(:quantity) }.by(quantity)
    end

    it 'removes the current shipment' do
      expect { subject }.to change { Spree::Fulfillment.count }.by(-1)
    end
  end

  context 'when the desired shipment is not yet persisted' do
    let(:current_shipment_inventory_unit_count) { 2 }
    let(:quantity) { 1 }

    let(:desired_shipment) { order.shipments.build(stock_location: current_shipment.stock_location) }

    it 'adds the desired inventory units to the desired shipment' do
      expect { subject }.to change { Spree::Fulfillment.count }.by(1)
    end

    it 'updates desired shipment cost after selecting the shipping rate' do
      Spree::DeliveryMethod.delete_all
      calculator = Spree::Calculator::Shipping::FlatRate.create!(preferred_amount: 10)
      shipping_method_that_should_be_selected = Spree::DeliveryMethod.create!(name: 'UPS Ground 1', calculator: calculator)

      subject

      expect(desired_shipment.reload.delivery_method).to eq(shipping_method_that_should_be_selected)
      expect(desired_shipment.reload.cost).to eq(10)
    end

    context 'if the desired shipment is invalid' do
      let(:desired_shipment) { order.shipments.build(stock_location_id: 99_999_999) }

      it 'is not successful' do
        expect(subject).to be false
      end

      it 'has an activemodel error hash' do
        subject
        expect(shipment_splitter.errors.messages).to eq(desired_stock_location: ["can't be blank"])
      end
    end
  end

  context 'when stock_level is last on_hand' do
    before do
      variant.stock_levels.first.update_column(:count_on_hand, 1)
    end

    let(:current_shipment_inventory_unit_count) { 1 }
    let(:quantity) { 1 }

    it 'is successful' do
      expect(subject).to be true
    end

    it 'has inventory unit on_hand' do
      subject
      expect(desired_shipment.inventory_units.first.state).to eq('on_hand')
    end
  end
end
