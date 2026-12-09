require 'spec_helper'

RSpec.describe Spree::PriceList, 'membership events', events: true do
  let(:store) { @default_store }
  let(:price_list) { create(:price_list, store: store) }
  let!(:product) { create(:product, store: store) }
  let!(:other_product) { create(:product, store: store) }

  before { Spree::Events.reset! }

  after { Spree::Events.reset! }

  def published(*event_names)
    captured = Hash.new { |hash, key| hash[key] = [] }
    event_names.each do |name|
      Spree::Events.subscribe(name, async: false) { |event| captured[name] << event }
    end
    Spree::Events.activate!
    yield
    event_names.one? ? captured[event_names.first] : captured
  end

  describe 'adding products' do
    it 'announces one event per product that joined' do
      events = published('price_list_product.created') do
        price_list.add_products([product.id, other_product.id])
      end

      expect(events.size).to eq(2)
    end

    it "attributes the event to the list's own store" do
      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events.first.store_id).to eq(store.id)
    end

    it 'says nothing for a product the list already prices' do
      price_list.add_products([product.id])

      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events).to be_empty
    end

    it 'announces only the product that is new to the list' do
      price_list.add_products([product.id])

      events = published('price_list_product.created') do
        price_list.add_products([product.id, other_product.id])
      end

      expect(events.size).to eq(1)
    end

    it 'says nothing for a product the list prices only above quantity one' do
      price_list.add_products([product.id])
      price_list.prices.where(min_quantity: 1).delete_all
      create(:price, variant: product.default_variant, price_list: price_list, min_quantity: 6, amount: 5)

      events = published('price_list_product.created') { price_list.add_products([product.id]) }

      expect(events).to be_empty
    end
  end

  describe 'removing products' do
    before { price_list.add_products([product.id, other_product.id]) }

    it 'announces one event per product that left' do
      events = published('price_list_product.deleted') do
        price_list.remove_products([product.id, other_product.id])
      end

      expect(events.size).to eq(2)
    end

    it 'says nothing for a product the list never priced' do
      price_list.remove_products([product.id])

      events = published('price_list_product.deleted') { price_list.remove_products([product.id]) }

      expect(events).to be_empty
    end
  end

  describe 'deleting the product' do
    let(:other_list) { create(:price_list, store: store) }

    before do
      price_list.add_products([product.id, other_product.id])
      other_list.add_products([product.id])
    end

    it 'announces one event per list the product was on' do
      events = published('price_list_product.deleted') { product.destroy! }

      expect(events.map { |event| event.payload['id'] }).to contain_exactly(
        price_list.prefixed_id, other_list.prefixed_id
      )
      expect(price_list.reload.product_ids).to eq([other_product.id])
    end

    it 'announces it once when several variants were priced on the list' do
      variant = create(:variant, product: product)
      price_list.add_products([product.id])
      expect(price_list.prices.where(variant_id: variant.id)).to exist

      events = published('price_list_product.deleted') { product.destroy! }

      expect(events.count { |event| event.payload['id'] == price_list.prefixed_id }).to eq(1)
    end

    it 'leaves a list the catalog owns to the catalog when its assortment holds the product' do
      create(:catalog, store: store, price_list: other_list).catalog_products.create!(product: product)

      events = published('price_list_product.deleted') { product.destroy! }

      expect(events.map { |event| event.payload['id'] }).to eq([price_list.prefixed_id])
    end

    it "announces a catalog's list when its assortment never held the product" do
      create(:catalog, store: store, price_list: other_list)

      events = published('price_list_product.deleted') { product.destroy! }

      expect(events.map { |event| event.payload['id'] }).to contain_exactly(
        price_list.prefixed_id, other_list.prefixed_id
      )
    end

    it 'announces a product deleted by two requests at once only once' do
      stale = Spree::Product.find(product.id)

      events = published('price_list_product.deleted') do
        product.destroy!
        stale.destroy!
      end

      expect(events.size).to eq(2)
    end

    # A price writer committed a row on a list the delete had not locked.
    context 'when a list prices the product after the delete took its locks' do
      let(:late_list) { create(:price_list, store: store) }

      before do
        late_list
        priced = false
        allow(Spree::PriceList).to receive(:lock_for_membership_change).and_wrap_original do |original, ids|
          locked = original.call(ids)
          unless priced
            priced = true
            Spree::Price.insert_all([{ variant_id: product.default_variant.id, currency: 'USD', amount: 5,
                                       price_list_id: late_list.id, min_quantity: 1,
                                       created_at: Time.current, updated_at: Time.current }])
          end
          locked
        end
      end

      it 'announces that list too when the product is deleted' do
        events = published('price_list_product.deleted') { product.destroy! }

        expect(events.map { |event| event.payload['id'] }).to include(late_list.prefixed_id)
      end

      it 'still touches that list, once the delete no longer holds its rows' do
        expect { product.destroy! }.to(change { late_list.reload.updated_at })
      end

      it 'announces that list too when the variant is deleted' do
        create(:variant, product: product)

        events = published('price_list_product.deleted') { product.default_variant.destroy! }

        expect(events.map { |event| event.payload['id'] }).to include(late_list.prefixed_id)
      end
    end

    it 'announces nothing when the same instance is destroyed again' do
      product.destroy!

      events = published('price_list_product.deleted') { product.destroy! }

      expect(events).to be_empty
    end

    it 'announces nothing when the same variant instance is destroyed again' do
      variant = create(:variant, product: product)
      price_list.add_products([product.id])
      price_list.prices.where.not(variant_id: variant.id).delete_all
      other_list.prices.delete_all
      variant.destroy!

      events = published('price_list_product.deleted') { variant.destroy! }

      expect(events).to be_empty
    end

    it 'stays silent inside an Spree::Events.disable block' do
      events = published('price_list_product.deleted') { Spree::Events.disable { product.destroy! } }

      expect(events).to be_empty
    end
  end

  describe 'deleting a variant' do
    # The dependent destroy announces the rows as a lock taken after the list
    # locks reads them, so a concurrent update waits instead of going unseen.
    it 'locks its price rows after its lists and before removing them' do
      price_list.add_products([product.id])
      variant = product.default_variant
      create(:variant, product: product)
      steps = []
      allow(Spree::PriceList).to receive(:lock_for_membership_change).and_wrap_original do |original, ids|
        steps << :list_lock
        original.call(ids)
      end
      allow_any_instance_of(ActiveRecord::Relation).to receive(:lock).and_wrap_original do |original, *args|
        steps << :row_lock if original.receiver.klass <= Spree::Price
        original.call(*args)
      end
      quoted_prices = Spree::Price.connection.quote_table_name(Spree::Price.table_name)
      on_sql = lambda do |*, payload|
        steps << :row_write if payload[:sql].match?(/\AUPDATE #{Regexp.escape(quoted_prices)}/i)
      end

      ActiveSupport::Notifications.subscribed(on_sql, 'sql.active_record') { variant.destroy! }

      expect(steps.index(:list_lock)).to be < steps.index(:row_lock)
      expect(steps.index(:row_lock)).to be < steps.index(:row_write)
    end

    let!(:variant) { create(:variant, product: product) }
    let!(:other_variant) { create(:variant, product: product) }

    before { price_list.add_products([product.id]) }

    it 'says nothing while another variant of the product is still on the list' do
      events = published('price_list_product.deleted') { variant.destroy! }

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to eq([product.id])
    end

    it 'announces the product leaving when its last priced variant goes' do
      price_list.prices.where.not(variant_id: variant.id).delete_all

      events = published('price_list_product.deleted') { variant.destroy! }

      expect(events.map { |event| event.payload['id'] }).to eq([price_list.prefixed_id])
    end
  end

  describe 'deleting price rows one at a time' do
    before { price_list.add_products([product.id, other_product.id]) }

    it 'announces the product once its last row on the list goes' do
      events = published('price_list_product.deleted') do
        price_list.prices.where(variant_id: product.default_variant.id).find_each(&:destroy!)
      end

      expect(events.map { |event| event.payload['id'] }).to eq([price_list.prefixed_id])
      expect(price_list.reload.product_ids).to eq([other_product.id])
    end

    it "announces it on a catalog's list even though the assortment keeps the product" do
      create(:catalog, store: store, price_list: price_list).catalog_products.create!(product: product)

      events = published('price_list_product.deleted') do
        price_list.prices.where(variant_id: product.default_variant.id).find_each(&:destroy!)
      end

      expect(events.size).to eq(1)
    end

    # The second request waited on the list lock with a stale copy of a row
    # the first already removed.
    it 'announces a row removed by two requests at once only once' do
      first, second = Array.new(2) do
        price_list.prices.find_by(variant_id: product.default_variant.id, currency: 'USD', min_quantity: 1)
      end
      price_list.prices.where(variant_id: product.default_variant.id).where.not(id: first.id).delete_all

      events = published('price_list_product.deleted') do
        first.destroy!
        second.destroy!
      end

      expect(events.size).to eq(1)
    end

    it 'announces a base price a concurrent update moved onto the list' do
      other = create(:product, store: store)
      base = other.default_variant.prices.base_prices.find_by!(currency: 'USD')
      Spree::Price.where(id: base.id).update_all(price_list_id: price_list.id)

      events = published('price_list_product.deleted', 'price_list_price.deleted') { base.destroy! }

      expect(events['price_list_product.deleted'].map { |event| event.payload['id'] }).to eq([price_list.prefixed_id])
      expect(events['price_list_price.deleted'].size).to eq(1)
    end

    # Price writers lock a list and then write its rows, so a destroy must
    # never hold the row while it waits for a list.
    it 'locks every list it reads the row on before it locks or writes the row' do
      other = create(:product, store: store)
      base = other.default_variant.prices.base_prices.find_by!(currency: 'USD')
      Spree::Price.where(id: base.id).update_all(price_list_id: price_list.id)
      steps = []
      allow(Spree::PriceList).to receive(:lock_for_membership_change).and_wrap_original do |original, ids|
        steps << [:list_lock, ids]
        original.call(ids)
      end
      allow_any_instance_of(ActiveRecord::Relation).to receive(:lock).and_wrap_original do |original, *args|
        steps << [:row_lock] if original.receiver.klass <= Spree::Price
        original.call(*args)
      end
      quoted_prices = Spree::Price.connection.quote_table_name(Spree::Price.table_name)
      on_sql = lambda do |*, payload|
        steps << [:row_write] if payload[:sql].match?(/\AUPDATE #{Regexp.escape(quoted_prices)}/i)
      end

      ActiveSupport::Notifications.subscribed(on_sql, 'sql.active_record') { base.destroy! }

      list_lock = steps.index([:list_lock, [price_list.id]])
      expect(steps.index([:row_lock])).to be > list_lock
      expect(steps.index([:row_write])).to be > list_lock
      expect(steps.rindex { |step| step.first == :list_lock }).to be < steps.index([:row_lock])
    end

    it 'touches the list so its cache key moves' do
      expect do
        price_list.prices.where(variant_id: product.default_variant.id).find_each(&:destroy!)
      end.to(change { price_list.reload.updated_at })
    end

    it 'says nothing while another row keeps the product on the list' do
      create(:price, variant: product.default_variant, price_list: price_list, currency: 'USD',
                     min_quantity: 6, amount: 5)

      events = published('price_list_product.deleted') do
        price_list.prices.find_by(variant_id: product.default_variant.id, min_quantity: 1).destroy!
      end

      expect(events).to be_empty
    end
  end

  describe 'through the catalog that owns the list' do
    let(:catalog) { create(:catalog, store: store, price_list: price_list) }

    it 'leaves the products the assortment brings to the catalog' do
      events = published('price_list_product.created') { catalog.add_products([product.id]) }

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to eq([product.id])
    end

    it 'leaves the products the assortment takes away to the catalog' do
      catalog.add_products([product.id])

      events = published('price_list_product.deleted') { catalog.remove_products([product.id]) }

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to be_empty
    end

    it 'carries a product priced onto the list into the assortment' do
      catalog

      events = published('catalog_product.created', 'price_list_product.created') do
        price_list.add_products([product.id])
      end

      expect(events['catalog_product.created'].size).to eq(1)
      expect(events['price_list_product.created']).to be_empty
      expect(catalog.reload.product_ids).to eq([product.id])
    end

    it 'carries it into the assortment even with nothing listening' do
      catalog

      events = published('catalog_product.created') do
        Spree::Events.disable { price_list.add_products([product.id]) }
      end

      expect(catalog.reload.product_ids).to eq([product.id])
      expect(events).to be_empty
    end

    it 'carries it into the assortment when the price writer is muted' do
      catalog

      events = published('catalog_product.created') do
        Spree::Events.disable do
          Spree::Prices::BulkUpsert.call(rows: [{ variant_id: product.default_variant.id, currency: 'USD',
                                                  price_list_id: price_list.id, amount: 5 }])
        end
      end

      expect(catalog.reload.product_ids).to eq([product.id])
      expect(events).to be_empty
    end

    it 'carries a product the price writer adds into the assortment' do
      catalog

      events = published('catalog_product.created', 'price_list_product.created') do
        Spree::Prices::BulkUpsert.call(rows: [{ variant_id: product.default_variant.id, currency: 'USD',
                                                price_list_id: price_list.id, amount: 5 }])
      end

      expect(events['catalog_product.created'].size).to eq(1)
      expect(events['price_list_product.created']).to be_empty
      expect(catalog.reload.product_ids).to eq([product.id])
    end

    it 'announces the assortment change when only lifecycle events are silenced' do
      catalog

      events = published('catalog_product.created') do
        Spree::Events.disable_lifecycle do
          Spree::Prices::BulkUpsert.call(rows: [{ variant_id: product.default_variant.id, currency: 'USD',
                                                  price_list_id: price_list.id, amount: 5 }])
        end
      end

      expect(events.size).to eq(1)
      expect(catalog.reload.product_ids).to eq([product.id])
    end
  end

  # Every price edit reaches Prices::BulkUpsert, which writes rows directly
  # rather than through #add_products. A row is what makes a product a member,
  # so pricing one the list did not carry puts it on the list.
  describe 'through a price write' do
    def price_row(a_product, amount, min_quantity: nil)
      { variant_id: a_product.default_variant.id, currency: 'USD', price_list_id: price_list.id,
        min_quantity: min_quantity, amount: amount }
    end

    it 'announces a product gaining its first price on the list' do
      events = published('price_list_product.created') do
        Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10)])
      end

      expect(events.size).to eq(1)
      expect(price_list.reload.product_ids).to eq([product.id])
    end

    it 'announces one event per product, not per rung' do
      events = published('price_list_product.created') do
        Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10), price_row(product, 8, min_quantity: 6)])
      end

      expect(events.size).to eq(1)
    end

    it 'says nothing when only the amount moves on a row the list already carried' do
      Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10)])

      events = published('price_list_product.created') do
        Spree::Prices::BulkUpsert.call(rows: [price_row(product, 7)])
      end

      expect(events).to be_empty
    end

    it 'says nothing for a product the list already carried a placeholder for' do
      price_list.add_products([product.id])

      events = published('price_list_product.created') do
        Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10)])
      end

      expect(events).to be_empty
    end

    it 'announces a product whose last row on the list is cleared' do
      Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10)])
      price_list.prices.where.not(currency: 'USD').delete_all

      events = published('price_list_product.deleted') do
        Spree::Prices::BulkUpsert.call(rows: [price_row(product, nil)])
      end

      expect(events.size).to eq(1)
      expect(price_list.reload.product_ids).to be_empty
    end

    it 'says nothing for a cleared rung while another keeps the product on the list' do
      Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10), price_row(product, 8, min_quantity: 6)])

      events = published('price_list_product.deleted') do
        Spree::Prices::BulkUpsert.call(rows: [price_row(product, nil, min_quantity: 6)])
      end

      expect(events).to be_empty
    end

    it 'says nothing for a base price, which joins no list' do
      events = published('price_list_product.created') do
        Spree::Prices::BulkUpsert.call(rows: [{ variant_id: product.default_variant.id,
                                                currency: 'USD', amount: 10 }])
      end

      expect(events).to be_empty
    end

    it 'stays silent inside an Spree::Events.disable block, as the catalog cascade is' do
      events = published('price_list_product.created') do
        Spree::Events.disable { Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10)]) }
      end

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to eq([product.id])
    end

    it 'announces nothing when the wider transaction is thrown away' do
      price_list

      events = published('price_list_product.created') do
        Spree::Price.transaction do
          Spree::Prices::BulkUpsert.call(rows: [price_row(product, 10)])
          raise ActiveRecord::Rollback
        end
      end

      expect(events).to be_empty
      expect(price_list.reload.product_ids).to be_empty
    end
  end
end
