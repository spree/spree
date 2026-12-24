require 'spec_helper'

module Spree
  describe StockTransfer, type: :model do
    use_record_fixtures

    let(:store) { Spree::Store.default }
    let(:source_location) do
      Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store
      )
    end
    let(:destination_location) do
      Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: store
      )
    end

    let(:stock_transfer) { build_transfer(store: store, reference: 'PO123').tap(&:save!) }

    def build_item(variant = spree_variants(:large_mug))
      Spree::StockTransferItem.new(variant: variant, quantity_shipped: 5)
    end

    def build_transfer(**attributes)
      described_class.new(
        source_location: source_location,
        destination_location: destination_location,
        items: [build_item],
        **attributes
      )
    end

    let(:new_record) { Spree::StockTransfer.new(source_location: spree_stock_locations(:shop), destination_location: spree_stock_locations(:warehouse)) }

    it_behaves_like 'metadata'
    it_behaves_like 'lifecycle events'

    describe 'defaults' do
      it 'opens as a draft with a number' do
        expect(stock_transfer).to be_draft
        expect(stock_transfer.number).to start_with('T')
        expect(stock_transfer.reference).to eq('PO123')
      end

      # The table carried no store until 6.0, which left the admin endpoint
      # unscoped: Spree::Base.for_store falls through to `self` when the store
      # has no matching association.
      it 'takes its store from the destination warehouse when none is given' do
        transfer = described_class.create!(
          source_location: source_location,
          destination_location: destination_location,
          items: [build_item]
        )

        expect(transfer.store).to eq(destination_location.store)
        expect(described_class.for_store(store)).to include(transfer)
      end
    end

    describe 'validations' do
      it 'refuses a transfer to the location it leaves from' do
        transfer = build_transfer(destination_location: source_location)

        expect(transfer).to be_invalid
        expect(transfer.errors[:source_location]).to include(I18n.t('spree.stock_transfer.errors.same_location'))
      end

      # Two locations from different stores would take units out of one
      # tenant's inventory and put them into another's.
      it 'refuses two warehouses belonging to different stores' do
        other_store_location = Spree::StockLocation.create!(
          name: 'Location 3',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: spree_stores(:other)
        )
        transfer = build_transfer(destination_location: other_store_location)

        expect(transfer).to be_invalid
        expect(transfer.errors[:destination_location]).to include(
          I18n.t('spree.stock_transfer.errors.locations_in_different_stores')
        )
      end

      it 'refuses two lines for the same variant' do
        transfer = build_transfer(items: [build_item(spree_variants(:shirt)), build_item(spree_variants(:shirt))])

        expect(transfer).to be_invalid
        expect(transfer.errors[:items]).to include(I18n.t('spree.errors.messages.duplicate_variant'))
      end

      # A draft is a packing list the merchant is still filling in; anything
      # past draft describes a box that physically exists.
      it 'allows an empty draft but not an empty shipped transfer' do
        transfer = build_transfer(items: [])

        expect(transfer).to be_valid

        transfer.status = 'in_transit'
        expect(transfer).to be_invalid
      end
    end

    describe 'totals' do
      subject(:transfer) { build_transfer(items: []).tap(&:save!) }

      before do
        transfer.items.create!(variant: spree_variants(:large_mug), quantity_shipped: 10, quantity_received: 7)
        transfer.items.create!(variant: spree_variants(:large_hoodie), quantity_shipped: 5, quantity_received: 5)
      end

      it 'sums what was promised and what arrived' do
        expect(transfer.items_count).to eq(2)
        expect(transfer.quantity_expected_total).to eq(15)
        expect(transfer.quantity_received_total).to eq(12)
      end

      it 'is under-received while any line is still owed' do
        expect(transfer).to be_short
        expect(transfer).not_to be_fully_received
        expect(transfer.status_after_receive).to eq('partially_received')
      end

      it 'is fully received once every line is complete' do
        transfer.items.each { |item| item.update!(quantity_received: item.quantity_shipped) }
        transfer.items.reset

        expect(transfer).to be_fully_received
        expect(transfer.status_after_receive).to eq('received')
      end
    end

    describe 'scopes' do
      it 'separates the trips still running from the ones that are over' do
        draft = build_transfer.tap(&:save!)
        received = build_transfer.tap(&:save!)
        source_location.restock(spree_variants(:large_mug), 5)
        Spree::StockTransfers::MarkInTransit.call(stock_transfer: received)
        Spree::StockTransfers::Receive.call(stock_transfer: received.reload)

        expect(described_class.open).to include(draft)
        expect(described_class.open).not_to include(received)
        expect(described_class.closed).to include(received)
      end
    end

    describe 'locations' do
      # A transfer is a record of a trip; deleting a warehouse at either end
      # must not leave it unreadable or invalid.
      it 'still reads a deleted source and destination' do
        stock_transfer
        source_location.destroy
        destination_location.destroy

        reloaded = described_class.find(stock_transfer.id)
        expect(reloaded.source_location).to eq(source_location)
        expect(reloaded.destination_location).to eq(destination_location)
        expect(reloaded).to be_valid
      end
    end

    describe '#editable?' do
      it 'is true only while the box can still be repacked' do
        expect(build_transfer).to be_editable
        expect(build_transfer(status: 'ready_to_ship')).not_to be_editable
      end
    end
  end
end
