require 'spec_helper'

RSpec.describe Spree::PriceList, 'price events', events: true do
  let(:store) { @default_store }
  let(:price_list) { create(:price_list, store: store) }
  let!(:product) { create(:product, store: store) }
  let(:variant) { product.default_variant }

  before { Spree::Events.reset! }

  after { Spree::Events.reset! }

  def published(*event_names)
    captured = Hash.new { |hash, key| hash[key] = [] }
    event_names.each do |name|
      Spree::Events.subscribe(name, async: false) { |event| captured[name] << event }
    end
    Spree::Events.activate!
    yield
    captured
  end

  it 'names the product every changed rung belongs to' do
    changes = nil
    allow_any_instance_of(Spree::PriceList).to receive(:publish_price_events) do |_, passed|
      changes = passed
    end

    Spree::Prices::BulkUpsert.call(rows: [{ variant_id: variant.id, currency: 'USD',
                                            price_list_id: price_list.id, amount: 9 }])

    expect(changes).to be_present
    expect(changes.map { |change| change[:product_id] }).to all(eq(product.id))
  end

  def write(amount, min_quantity: nil, list: price_list)
    Spree::Prices::BulkUpsert.call(
      rows: [{ variant_id: variant.id, currency: 'USD', price_list_id: list.id,
               min_quantity: min_quantity, amount: amount }]
    )
  end

  describe 'a rung the list did not charge before' do
    it 'announces it as created' do
      events = published('price_list_price.created', 'price_list_price.updated') { write(5) }

      expect(events['price_list_price.created'].size).to eq(1)
      expect(events['price_list_price.updated']).to be_empty
    end

    it 'announces a placeholder being filled in as created' do
      price_list.add_products([product.id])

      events = published('price_list_price.created') { write(5) }

      expect(events['price_list_price.created'].size).to eq(1)
    end
  end

  describe 'a rung the list already charged' do
    before { write(5) }

    it 'announces a new amount as updated' do
      events = published('price_list_price.created', 'price_list_price.updated') { write(7) }

      expect(events['price_list_price.created']).to be_empty
      expect(events['price_list_price.updated'].size).to eq(1)
    end

    it 'says nothing when the amount is written again unchanged' do
      events = published('price_list_price.created', 'price_list_price.updated') { write(5) }

      expect(events['price_list_price.created']).to be_empty
      expect(events['price_list_price.updated']).to be_empty
    end
  end

  describe 'a ladder' do
    it 'announces each rung it moves on its own' do
      write(5)

      events = published('price_list_price.created', 'price_list_price.updated') do
        Spree::Prices::BulkUpsert.call(
          rows: [{ variant_id: variant.id, currency: 'USD', price_list_id: price_list.id,
                   min_quantity: nil, amount: 4 },
                 { variant_id: variant.id, currency: 'USD', price_list_id: price_list.id,
                   min_quantity: 12, amount: 3 }]
        )
      end

      expect(events['price_list_price.updated'].size).to eq(1)
      expect(events['price_list_price.created'].size).to eq(1)
    end
  end

  it 'announces as the list even when a catalog owns it' do
    create(:catalog, store: store, price_list: price_list)

    events = published('price_list_price.created') { write(5) }

    expect(events['price_list_price.created'].size).to eq(1)
  end

  it 'says nothing for a base price, which belongs to no list' do
    events = published('price_list_price.created', 'price_list_price.updated') do
      Spree::Prices::BulkUpsert.call(
        rows: [{ variant_id: variant.id, currency: 'USD', amount: 9 }]
      )
    end

    expect(events['price_list_price.created']).to be_empty
    expect(events['price_list_price.updated']).to be_empty
  end

  it 'still writes the price with events off' do
    events = published('price_list_price.created') do
      Spree::Events.disable { write(5) }
    end

    expect(events['price_list_price.created']).to be_empty
    expect(price_list.prices.where(variant_id: variant.id).where.not(amount: nil)).to be_any
  end

  describe 'clearing a rung' do
    it 'announces the price that was removed' do
      write(10)

      events = published('price_list_price.deleted', 'price_list_price.updated') { write(nil) }

      expect(events['price_list_price.deleted'].size).to eq(1)
      expect(events['price_list_price.updated']).to be_empty
    end

    it 'leaves no row behind for the rung it cleared' do
      write(10)
      write(nil)

      expect(price_list.prices.where(variant_id: variant.id, min_quantity: 1)).to be_none
    end

    it 'says nothing when the clear finds no stored amount' do
      events = published('price_list_price.deleted') { write(nil) }

      expect(events['price_list_price.deleted']).to be_empty
    end
  end

  describe 'deleting the variant' do
    it 'announces each price the list charged for it' do
      write(10)
      write(8, min_quantity: 6)
      create(:variant, product: product)

      events = published('price_list_price.deleted') { variant.destroy! }

      expect(events['price_list_price.deleted'].size).to eq(2)
    end

    it 'announces a row removed by two requests at once only once, at its latest amount' do
      write(10)
      first, second = Array.new(2) { price_list.prices.find_by(variant_id: variant.id, min_quantity: 1) }
      write(12)
      announced = []
      allow_any_instance_of(Spree::PriceList).to receive(:publish_price_events).
        and_wrap_original do |original, changes|
          announced.concat(changes)
          original.call(changes)
        end

      events = published('price_list_price.deleted') do
        second.destroy!
        first.destroy!
      end

      expect(events['price_list_price.deleted'].size).to eq(1)
      expect(announced.pluck(:previous_amount)).to eq([12])
    end

    it 'names the row as it was removed, not as a stale copy last saw it' do
      write(10)
      stale = price_list.prices.find_by(variant_id: variant.id, min_quantity: 1)
      Spree::Price.where(id: stale.id).update_all(min_quantity: 4, amount: 9)
      announced = []
      allow_any_instance_of(Spree::PriceList).to receive(:publish_price_events).
        and_wrap_original do |original, changes|
          announced.concat(changes)
          original.call(changes)
        end

      published('price_list_price.deleted') { stale.destroy! }

      expect(announced.map { |change| change.values_at(:min_quantity, :previous_amount) }).to eq([[4, 9]])
    end

    context 'when the prices were preloaded before a concurrent repricing' do
      let(:announced) { [] }

      before do
        write(10)
        create(:variant, product: product)
        allow_any_instance_of(Spree::PriceList).to receive(:publish_price_events).
          and_wrap_original do |original, changes|
            announced.concat(changes)
            original.call(changes)
          end
      end

      it "announces the amount a deleted variant's row has once its lists are locked" do
        preloaded = Spree::Variant.includes(:prices).find(variant.id)
        write(12)
        announced.clear

        published('price_list_price.deleted') { preloaded.destroy! }

        expect(announced.pluck(:previous_amount)).to eq([12])
      end

      it "announces the amount a deleted product's row has once its lists are locked" do
        preloaded = Spree::Product.includes(variants: :prices).find(product.id)
        write(12)
        announced.clear

        published('price_list_price.deleted') { preloaded.destroy! }

        expect(announced.pluck(:previous_amount)).to eq([12])
      end
    end

    # On MySQL the first read fixes the transaction's snapshot, so the lock
    # comes before the lifecycle payload reads the row's associations.
    it 'locks the list before anything else in the destroy reads' do
      write(10)
      price = price_list.prices.find_by(variant_id: variant.id, min_quantity: 1)
      Spree::Events.activate!
      expect(Spree::PriceList).to receive(:lock_for_membership_change).ordered.and_call_original
      expect(price).to receive(:capture_pre_destroy_payload).ordered.and_call_original

      price.destroy!
    end

    it 'says nothing for a placeholder row, which charged nothing' do
      price_list.add_products([product.id])

      events = published('price_list_price.deleted') { product.destroy! }

      expect(events['price_list_price.deleted']).to be_empty
    end
  end
end
