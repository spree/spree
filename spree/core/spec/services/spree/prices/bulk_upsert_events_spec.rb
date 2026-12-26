require 'spec_helper'

RSpec.describe Spree::Prices::BulkUpsert, 'base price events', events: true do
  use_record_fixtures

  let(:store) { @default_store }
  let(:variant) { spree_products(:elsewhere).default_variant }
  let(:price) { variant.prices.listing.find_by!(currency: 'USD') }

  before do
    price.update_columns(amount: 10, compare_at_amount: 15)
    Spree::Events.reset!
  end

  after { Spree::Events.reset! }

  def write!(amount, compare_at_amount: 15, currency: 'USD')
    described_class.call(rows: [{ variant_id: variant.id, currency: currency,
                                  amount: amount, compare_at_amount: compare_at_amount }])
  end

  def published
    captured = []
    Spree::Events.subscribe('price.*', async: false) { |event| captured << event }
    Spree::Events.activate!
    yield
    captured
  end

  it 'announces an amount that moved, with the amounts it replaced' do
    events = published { write!(25, compare_at_amount: 30) }

    expect(events.map(&:name)).to eq(['price.updated'])
    expect(events.first.payload['id']).to eq(price.prefixed_id)
    expect(events.first.metadata).to include('previous_amount' => '10.00', 'previous_compare_at_amount' => '15.00')
  end

  it 'announces a compare-at amount that moved on its own' do
    events = published { write!(10, compare_at_amount: nil) }

    expect(events.map(&:name)).to eq(['price.updated'])
  end

  it 'says nothing when the same amounts are written again' do
    expect(published { write!(10) }).to be_empty
  end

  it 'announces a first price in a currency as created' do
    events = published { write!(20, currency: 'EUR') }

    expect(events.map(&:name)).to eq(['price.created'])
    expect(events.first.metadata).not_to have_key('previous_amount')
  end

  it 'announces a cleared price as deleted' do
    events = published { write!(nil) }

    expect(events.map(&:name)).to eq(['price.deleted'])
    expect(events.first.payload['id']).to eq(price.prefixed_id)
    expect(events.first.metadata).to include('previous_amount' => '10.00')
  end

  it 'leaves price list rows to their own events' do
    price_list = Spree::PriceList.create!(name: 'Price List 1', store: store)

    events = published do
      described_class.call(rows: [{ variant_id: variant.id, currency: 'USD', price_list_id: price_list.id, amount: 5 }])
    end

    expect(events).to be_empty
  end

  it 'stays silent while lifecycle events are disabled' do
    expect(published { Spree::Events.disable_lifecycle { write!(25) } }).to be_empty
    expect(price.reload.amount).to eq(25)
  end

  it 'stays silent when prices opt out of lifecycle events' do
    allow(Spree::Price).to receive(:publish_events).and_return(false)

    expect(published { write!(25) }).to be_empty
  end

  it 'announces an update when another writer has just added the first price' do
    allow(Spree::Price).to receive(:transaction).and_wrap_original do |original, *args, **options, &block|
      # Straight to the driver, as another process would, so this request's
      # query cache does not hear of it.
      unless variant.prices.exists?(currency: 'EUR')
        driver = Spree::Price.connection.raw_connection
        driver.public_send(
          %i[execute exec query].find { |name| driver.respond_to?(name) },
          "INSERT INTO #{Spree::Price.table_name} (variant_id, currency, amount, min_quantity, created_at, updated_at) " \
          "VALUES (#{variant.id}, 'EUR', 20, 1, '2026-01-01', '2026-01-01')"
        )
      end
      original.call(*args, **options, &block)
    end

    events = published { Spree::Price.cache { write!(25, currency: 'EUR') } }

    expect(events.map(&:name)).to eq(['price.updated'])
    expect(events.first.metadata).to include('previous_amount' => '20.00')
  end

  it 'announces the row it changed when MySQL holds two for one price' do
    skip 'Only MySQL allows a second row' unless Spree.mysql?

    now = Time.current
    Spree::Price.insert_all([{ variant_id: variant.id, currency: 'USD', amount: 25, min_quantity: 1, created_at: now, updated_at: now }])

    events = published { write!(25) }

    expect(events.map(&:name)).to eq(['price.updated'])
    expect(events.first.payload['id']).to eq(price.prefixed_id)
    expect(events.first.metadata).to include('previous_amount' => '10.00')
  end

  it 'changes the price in force rather than an older placeholder' do
    price.update_columns(amount: nil, compare_at_amount: nil)
    now = Time.current
    Spree::Price.insert_all([{ variant_id: variant.id, currency: 'USD', amount: 30, min_quantity: 1, created_at: now, updated_at: now }])
    in_force = variant.prices.listing.find_by!(currency: 'USD')

    events = published { write!(25) }

    expect(events.map(&:name)).to eq(['price.updated'])
    expect(events.first.payload['id']).to eq(in_force.prefixed_id)
    expect(events.first.metadata).to include('previous_amount' => '30.00')
    expect(Spree::Price.where(variant_id: variant.id, currency: 'USD').pluck(:id, :amount)).to eq([[in_force.id, 25]])
  end

  context 'when the caller is working in another store' do
    let(:store) { spree_stores(:other) }

    before { Spree::Current.store = @default_store }

    it "belongs to the product's store" do
      events = published { write!(25) }

      expect(events.map(&:store_id)).to eq([store.id])
      expect(Spree::Current.store).to eq(@default_store)
    end

    it "belongs to the product's store when the price is saved on its own" do
      events = published { Spree::Price.find(price.id).update!(amount: 25) }

      expect(events.map(&:store_id)).to eq([store.id])
    end
  end

  it 'announces nothing when the wider transaction is rolled back' do
    events = published do
      Spree::Price.transaction do
        write!(25)
        raise ActiveRecord::Rollback
      end
    end

    expect(events).to be_empty
  end
end
