require 'spec_helper'

RSpec.describe Spree::Reporting::Query do
  use_record_fixtures

  let(:store) { @default_store }

  # The fixture orders were completed an hour ago and some are paid, which most
  # reports would count. They are long past here; an example sells its own.
  before do
    Spree::Order.complete.update_all(completed_at: 10.years.ago)
    Spree::Payment.update_all(created_at: 10.years.ago)
  end

  def sell(name, completed_at:, **attributes)
    spree_orders(name).tap { |order| order.update!(completed_at: completed_at, **attributes) }
  end

  def pay(order, amount: order.total, **attributes)
    Spree::Payment.create!(
      order: order,
      amount: amount,
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      **attributes
    )
  end

  def refund(order, amount:, **attributes)
    Spree::Refund.create!(
      order: order,
      payment: pay(order),
      reason: Spree::RefundReason.create!(name: 'Goodwill'),
      transaction_id: 'refund-1',
      status: 'completed',
      amount: amount,
      **attributes
    )
  end

  def run(params)
    described_class.new(store: store, params: params).execute
  end

  def query_for(metrics)
    described_class.new(store: store, params: { metrics: metrics })
  end

  describe 'validation' do
    it 'rejects unknown metrics naming the valid ones' do
      expect { run(metrics: %w[nope]) }.to raise_error(Spree::Reporting::UnknownMember, /net_sales/)
    end

    it 'rejects unknown dimensions' do
      expect { run(metrics: %w[orders], dimensions: %w[nope]) }.to raise_error(Spree::Reporting::UnknownMember)
    end

    it 'rejects empty metrics' do
      expect { run(metrics: []) }.to raise_error(Spree::Reporting::InvalidQuery, /metrics/)
    end

    it 'rejects invalid grains' do
      expect { run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'decade' }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /grain/)
    end

    it 'rejects invalid filter ops' do
      expect { run(metrics: %w[orders], filters: [{ dimension: 'channel', op: 'matches', value: 'x' }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /op/)
    end

    it 'rejects order-based metrics grouped by line-item dimensions' do
      expect { run(metrics: %w[total_sales], dimensions: %w[category]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /cannot be grouped/)
    end

    it 'rejects sorting by a metric that was not requested' do
      expect { run(metrics: %w[orders], dimensions: %w[customer], sort: '-net_sales') }
        .to raise_error(Spree::Reporting::InvalidQuery, /sort/)
    end

    it 'raises on a channel filter from another store' do
      foreign_channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: spree_stores(:other))
      expect { run(metrics: %w[orders], filters: [{ dimension: 'channel', op: 'eq', value: foreign_channel.prefixed_id }]) }
        .to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe 'contract shape' do
    it 'rejects malformed shapes as invalid queries, never as server errors' do
      expect { run(metrics: { a: 'b' }) }.to raise_error(Spree::Reporting::InvalidQuery)
      expect { run(metrics: %w[orders], dimensions: [{ grain: 'day' }]) }.to raise_error(Spree::Reporting::InvalidQuery)
      expect { run(metrics: %w[orders], filters: %w[channel]) }.to raise_error(Spree::Reporting::InvalidQuery)
      expect { run(metrics: %w[orders], time_range: 'last_month') }.to raise_error(Spree::Reporting::InvalidQuery)
    end

    it 'refuses a filter value that is a nested list or an object' do
      expect { run(metrics: %w[orders], filters: [{ dimension: 'country', op: 'in', value: [%w[US CA]] }]) }.
        to raise_error(Spree::Reporting::InvalidQuery, /country takes a string/)
      expect { run(metrics: %w[orders], filters: [{ dimension: 'payment_status', op: 'eq', value: { a: 'b' } }]) }.
        to raise_error(Spree::Reporting::InvalidQuery, /payment_status takes a string/)
    end

    it 'takes false as a filter value and still refuses a missing one' do
      result = run(metrics: %w[orders], filters: [{ dimension: 'payment_status', op: 'eq', value: false }])
      expect(result.totals[:orders][:value]).to eq(0)

      [nil, '', []].each do |missing|
        expect { run(metrics: %w[orders], filters: [{ dimension: 'payment_status', op: 'eq', value: missing }]) }.
          to raise_error(Spree::Reporting::InvalidQuery, /requires a value/)
      end
    end

    it 'compares a numeric filter value as text instead of failing in the database' do
      result = run(metrics: %w[orders], filters: [{ dimension: 'country', op: 'in', value: [123] }])

      expect(result.totals[:orders][:value]).to eq(0)
    end

    it 'refuses a limit that is not a positive integer' do
      expect { run(metrics: %w[orders], dimensions: %w[channel], limit: 'abc') }
        .to raise_error(Spree::Reporting::InvalidQuery, /limit/)
      expect { run(metrics: %w[orders], dimensions: %w[channel], limit: 0) }
        .to raise_error(Spree::Reporting::InvalidQuery, /limit/)
    end

    it 'refuses partial times instead of filling in today' do
      expect { run(metrics: %w[orders], time_range: { since: '09:00' }) }
        .to raise_error(Spree::Reporting::InvalidQuery, /ISO 8601/)
    end

    it 'widens a date-only until to the end of that day' do
      sell(:placed, completed_at: 1.hour.ago)
      result = run(metrics: %w[orders], time_range: { since: 2.days.ago.to_date.to_s, until: Date.current.to_s })
      expect(result.totals[:orders][:value]).to eq(1)
    end
  end

  describe '#previous_time_range' do
    it 'keeps midnight edges across a DST change by shifting whole days' do
      allow(store).to receive(:preferred_timezone).and_return('Europe/Warsaw')
      query = described_class.new(store: store, params: { metrics: %w[orders], time_range: { since: '2026-03-20', until: '2026-04-02' } })

      previous = query.previous_time_range
      expect(previous.first.in_time_zone('Europe/Warsaw').strftime('%F %T')).to eq('2026-03-06 00:00:00')
      expect(previous.last.in_time_zone('Europe/Warsaw').strftime('%F %T')).to eq('2026-03-19 23:59:59')
    end

    it 'shifts a range of whole calendar months by the same number of months' do
      query = described_class.new(store: store, params: { metrics: %w[orders], time_range: { since: '2026-07-01', until: '2026-09-30' } })

      previous = query.previous_time_range
      expect(previous.first.strftime('%F %T')).to eq('2026-04-01 00:00:00')
      expect(previous.last.strftime('%F %T')).to eq('2026-06-30 23:59:59')

      query = described_class.new(store: store, params: { metrics: %w[orders], time_range: { since: '2026-03-01', until: '2026-03-31' } })
      expect(query.previous_time_range.first.to_date.to_s).to eq('2026-02-01')
      expect(query.previous_time_range.last.to_date.to_s).to eq('2026-02-28')
    end
  end

  describe 'time presets' do
    it 'resolves named presets in the store timezone' do
      query = described_class.new(store: store, params: { metrics: %w[orders], time_range: { preset: 'yesterday' } })
      expect(query.time_range.first).to eq(1.day.ago.in_time_zone(query.time_zone).beginning_of_day)
      expect(query.time_range.last).to eq(1.day.ago.in_time_zone(query.time_zone).end_of_day)

      query = described_class.new(store: store, params: { metrics: %w[orders], time_range: { preset: 'last_month' } })
      expect(query.time_range.first).to eq(1.month.ago.in_time_zone(query.time_zone).beginning_of_month)

      query = described_class.new(store: store, params: { metrics: %w[orders], time_range: { preset: 'last_4_weeks' } })
      expect(query.time_range.first.to_date).to eq(4.weeks.ago.in_time_zone(query.time_zone).to_date)
    end

    it 'rejects unknown presets naming the valid ones' do
      expect { described_class.new(store: store, params: { metrics: %w[orders], time_range: { preset: 'fortnight' } }) }
        .to raise_error(Spree::Reporting::InvalidQuery, /last_month/)
    end
  end

  describe 'week grain' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }

    it 'buckets by ISO week start and zero-fills the range' do
      result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'week' }],
                   time_range: { since: 3.weeks.ago.to_date.to_s, until: Time.current.to_date.to_s })

      buckets = result.rows.map { |row| row[:dimensions][:completed_at] }
      expect(buckets).to all(satisfy { |b| Date.parse(b).monday? })
      expect(buckets.length).to be_between(4, 5)
      expect(result.rows.sum { |row| row[:metrics][:orders][:value] }).to eq(1)
    end
  end

  describe 'extended vocabulary' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }

    it 'groups by shipping country from the line-items base too' do
      by_orders = run(metrics: %w[orders], dimensions: %w[country])
      by_items = run(metrics: %w[units_sold], dimensions: %w[country])

      code = order.ship_address.country_code
      expect(by_orders.rows.first[:dimensions][:country]).to eq(code)
      expect(by_items.rows.first[:dimensions][:country]).to eq(code)
    end

    it 'exposes money breakdown metrics' do
      result = run(metrics: %w[discounts shipping taxes])
      expect(result.totals[:shipping][:value]).to eq(order.delivery_total.to_f.round(2))
      expect(result.totals.keys).to contain_exactly(:discounts, :shipping, :taxes)
    end

    it 'ranks variants' do
      result = run(metrics: %w[units_sold], dimensions: %w[variant], sort: '-units_sold')
      expect(result.rows.first[:dimensions][:variant]).to eq(order.line_items.first.variant_id)
    end
  end

  describe 'the sales chain' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }

    it 'derives gross sales from the line prices before discounts' do
      line = order.line_items.first
      result = run(metrics: %w[gross_sales])
      expect(result.totals[:gross_sales][:value]).to eq((line.price * line.quantity).to_f.round(2))
    end

    it 'nets refunds out of returns, net sales and total sales' do
      before_refund = run(metrics: %w[net_sales total_sales returns])
      expect(before_refund.totals[:returns][:value]).to eq(0.0)

      refund(order, amount: 5)

      after_refund = run(metrics: %w[net_sales total_sales returns])
      expect(after_refund.totals[:returns][:value]).to eq(5.0)
      expect(after_refund.totals[:total_sales][:value]).to eq(before_refund.totals[:total_sales][:value] - 5)
      expect(after_refund.totals[:net_sales][:value]).to be < before_refund.totals[:net_sales][:value]
    end

    it 'apportions a refund across every line so net sales drops by the whole amount' do
      Spree::LineItem.create!(order: order, variant: spree_variants(:shirt), price: 30, quantity: 1)
      order.line_items.reload
      order.line_items.each { |line| line.update_columns(pre_tax_amount: line.price * line.quantity) }
      before_refund = run(metrics: %w[net_sales])

      refund(order, amount: 12)

      after_refund = run(metrics: %w[net_sales])
      expect(after_refund.totals[:net_sales][:value]).to eq((before_refund.totals[:net_sales][:value] - 12).round(2))
    end

    # A return gives back the tax with the goods. Netted from net sales whole,
    # the tax would come off a figure that never contained it.
    it 'nets the goods a refund gave back from net sales and its tax from taxes' do
      order.line_items.each { |line| line.update_columns(pre_tax_amount: line.price * line.quantity) }
      metrics = %w[net_sales taxes returns total_sales]
      before_refund = run(metrics: metrics).totals.transform_values { |total| total[:value] }

      refund(order, amount: 11, tax_amount: 1)

      after_refund = run(metrics: metrics).totals.transform_values { |total| total[:value] }
      expect(after_refund[:net_sales]).to eq((before_refund[:net_sales] - 10).round(2))
      expect(after_refund[:taxes]).to eq((before_refund[:taxes] - 1).round(2))
      expect(after_refund[:returns]).to eq(10.0)
      expect(after_refund[:total_sales]).to eq((before_refund[:total_sales] - 11).round(2))
    end

    it 'counts an order once however many refunds it carries' do
      payment = pay(order)
      2.times do
        create_refund(
          transaction_id: "refund-#{SecureRandom.hex(3)}",
          reason: Spree::RefundReason.create!(name: "Goodwill #{SecureRandom.hex(3)}"),
          amount: 4,
          payment: payment,
          order: order
        )
      end

      result = run(metrics: %w[returns orders])
      expect(result.totals[:returns][:value]).to eq(8.0)
      expect(result.totals[:orders][:value]).to eq(1)
    end

    it 'reports a duty as a duty and does not count it again as a fee' do
      Spree::Fee.create!(label: 'Handling fee', order: order, kind: 'duty', amount: 7)
      Spree::Fee.create!(label: 'Handling fee', order: order, kind: 'handling', amount: 3)
      order.update_columns(fee_total: 10)

      result = run(metrics: %w[duties fees])
      expect(result.totals[:duties][:value]).to eq(7.0)
      expect(result.totals[:fees][:value]).to eq(3.0)
    end

    it 'treats an uncosted variant as zero cost and reports margin as a percentage' do
      order.line_items.first.update_columns(cost_price: nil)
      result = run(metrics: %w[cost_of_goods gross_profit gross_margin net_sales])

      expect(result.totals[:cost_of_goods][:value]).to eq(0.0)
      expect(result.totals[:gross_profit][:value]).to eq(result.totals[:net_sales][:value])
      expect(result.totals[:gross_margin][:value]).to eq(100.0)
    end
  end

  describe 'customer type' do
    let(:customer) { create_customer(email: 'customer1@example.com') }
    let!(:first) { sell(:placed, customer: customer, email: customer.email, completed_at: 10.days.ago) }
    let!(:second) { sell(:other_placed, customer: customer, email: customer.email, completed_at: 3.days.ago) }

    it 'calls an order returning when the same buyer completed an earlier one' do
      result = run(metrics: %w[orders], dimensions: %w[customer_type],
                   time_range: { since: 20.days.ago.to_date.to_s, until: Date.current.to_s })

      counts = result.rows.to_h { |row| [row[:dimensions][:customer_type], row[:metrics][:orders][:value]] }
      expect(counts['first_time']).to eq(1)
      expect(counts['returning']).to eq(1)
    end
  end

  describe 'company breakdown' do
    let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }

    before { order.update_columns(company_id: company.id) }

    it 'ranks the organisations that bought' do
      result = run(metrics: %w[total_sales orders], dimensions: %w[company])

      expect(result.rows.first[:dimensions][:company]).to eq(company.id)
      expect(result.rows.first[:metrics][:orders][:value]).to eq(1)
    end

    it 'requires permission to read the buying organisation' do
      query = described_class.new(store: store, params: { metrics: %w[orders], dimensions: %w[company] })

      expect(query.required_subjects).to include(Spree::Company)
      expect(query.required_key_scopes).to contain_exactly('read_customers')
    end
  end

  describe 'seller payout' do
    let!(:seller) { Spree::Seller.create!(name: 'Seller 1', status: 'approved', terms_accepted_at: Time.current, store: store) }
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }
    let(:line_item) { order.line_items.first }

    before do
      line_item.update_columns(seller_id: seller.id)
      Spree::CommissionLine.create!(order: order, line_item: line_item, seller: seller, kind: 'percentage', rate: 10,
                                    amount: 2, total: 2, currency: order.currency)
    end

    it 'pays the seller what is left of their lines after the commission' do
      result = run(metrics: %w[net_sales commission seller_payout], dimensions: %w[seller])

      row = result.rows.first
      expect(row[:dimensions][:seller]).to eq(seller.id)
      expect(row[:metrics][:commission][:value]).to eq(2.0)
      expect(row[:metrics][:seller_payout][:value]).to eq(row[:metrics][:net_sales][:value] - 2)
    end
  end

  # Money in different currencies is never converted or added, so a money
  # metric answers in one currency. A count is not money — scoping it would
  # answer "how many orders did we take" with only part of the trade.
  describe 'currency scope' do
    let!(:usd_order) { sell(:placed, completed_at: 2.days.ago) }
    let!(:eur_order) { sell(:other_placed, currency: 'EUR', completed_at: 2.days.ago) }

    it 'counts every currency when nothing in the question is money' do
      result = run(metrics: %w[orders])
      expect(result.totals[:orders][:value]).to eq(2)
    end

    it 'still answers money in one currency' do
      result = run(metrics: %w[total_sales])
      expect(result.totals[:total_sales][:value]).to eq(usd_order.total)
    end

    # The pair in one query: the money figure narrows, the count does not, so
    # asking for both must not silently narrow the count too.
    it 'narrows the whole query once any part of it is money' do
      result = run(metrics: %w[orders total_sales])
      expect(result.totals[:orders][:value]).to eq(1)
    end

    it 'treats a ratio as money when either side is' do
      expect(query_for(%w[average_order_value]).scope_currency).to eq(store.default_currency)
      expect(query_for(%w[orders customers]).scope_currency).to be_nil
    end
  end

  describe 'time range bounds' do
    it 'refuses a range too wide to chart, however it was asked for' do
      expect do
        run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'day' }],
            time_range: { preset: 'last_500000_days' })
      end.to raise_error(Spree::Reporting::InvalidQuery, /more than the/)

      expect do
        run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'day' }],
            time_range: { since: '0001-01-01', until: '2026-01-01' })
      end.to raise_error(Spree::Reporting::InvalidQuery, /more than the/)
    end

    it 'still allows a range a merchant would plausibly read' do
      result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'month' }],
                   time_range: { preset: 'last_36_months' })
      expect(result.rows.size).to eq(37)
    end
  end

  describe 'the payments family' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }
    let!(:payment) { pay(order, amount: 30, status: 'completed') }

    it 'counts what was taken, net of what went back through the same instrument' do
      result = run(metrics: %w[payments_received payments_refunded net_payments payments_count])
      expect(result.totals[:payments_received][:value]).to eq(30.0)
      expect(result.totals[:net_payments][:value]).to eq(30.0)
      expect(result.totals[:payments_count][:value]).to eq(1)

      create_refund(
        transaction_id: 'refund-2',
        reason: Spree::RefundReason.create!(name: 'Goodwill 2'),
        amount: 12,
        payment: payment,
        order: order
      )

      after = run(metrics: %w[payments_received payments_refunded net_payments])
      expect(after.totals[:payments_refunded][:value]).to eq(12.0)
      expect(after.totals[:net_payments][:value]).to eq(18.0)
    end

    # The currency lives on the order, and the totals are formatted in one
    # currency — so a payment taken in another must not be added into them.
    it 'counts only payments taken in the currency asked for' do
      other = sell(:other_placed, currency: 'EUR', completed_at: 3.days.ago)
      pay(other, amount: 99, status: 'completed')

      result = run(metrics: %w[payments_received payments_count])
      expect(result.totals[:payments_received][:value]).to eq(30.0)
      expect(result.totals[:payments_count][:value]).to eq(1)
    end

    it 'breaks payments down by the instrument that took them' do
      result = run(metrics: %w[net_payments], dimensions: %w[payment_method])
      expect(result.rows.first[:dimensions][:payment_method]).to eq(payment.payment_method_id)
    end

    it 'leaves a failed charge out of the money but counts it as a failure' do
      pay(order, amount: 99, status: 'failed')

      result = run(metrics: %w[payments_received payments_failed])
      expect(result.totals[:payments_received][:value]).to eq(30.0)
      expect(result.totals[:payments_failed][:value]).to eq(1)
    end

    describe 'by failure reason' do
      before do
        2.times { pay(order, amount: 5, status: 'failed', failure_kind: 'declined') }
        pay(order, amount: 5, status: 'failed', failure_kind: 'source_invalid')
        # Failed before gateways classified failures.
        pay(order, amount: 5, status: 'failed', failure_kind: nil)
      end

      def failures_by_reason(filters)
        result = run(metrics: %w[payments_failed], dimensions: %w[failure_kind], filters: filters)
        result.rows.to_h { |row| [row[:dimensions][:failure_kind], row[:metrics][:payments_failed][:value]] }
      end

      it 'counts failed charges per reason, with an unclassified one in its own group' do
        failed_only = [{ dimension: 'payment_result', op: 'eq', value: 'failed' }]
        expect(failures_by_reason(failed_only)).to eq('declined' => 2, 'source_invalid' => 1, nil => 1)
      end

      it 'names each reason and the unclassified group for people' do
        result = run(metrics: %w[payments_failed], dimensions: %w[failure_kind])
        hydration = Spree::Reporting::Hydration.new(result, store: store, params: {})

        expect(hydration.label(:failure_kind, 'source_invalid')).to eq("Payment method can't be used")
        expect(hydration.label(:failure_kind, nil)).to eq('Unassigned')
      end

      it 'narrows to one reason' do
        expect(failures_by_reason([{ dimension: 'failure_kind', op: 'eq', value: 'declined' }])).to eq('declined' => 2)
      end

      describe 'by category' do
        before do
          pay(order, amount: 5, status: 'failed', failure_kind: 'insufficient_funds')
          pay(order, amount: 5, status: 'failed', failure_kind: 'expired_card')
        end

        def failures_by_general_kind(filters = [])
          result = run(metrics: %w[payments_failed], dimensions: %w[failure_category], filters: filters)
          result.rows.to_h { |row| [row[:dimensions][:failure_category], row[:metrics][:payments_failed][:value]] }
        end

        it 'counts each specific reason under its category, with an unclassified one in its own group' do
          failed_only = [{ dimension: 'payment_result', op: 'eq', value: 'failed' }]
          expect(failures_by_general_kind(failed_only)).to eq('declined' => 3, 'source_invalid' => 2, nil => 1)
        end

        it 'narrows to one category' do
          filters = [{ dimension: 'failure_category', op: 'eq', value: 'source_invalid' }]
          expect(failures_by_general_kind(filters)).to eq('source_invalid' => 2)
        end
      end
    end

    it 'refuses to answer a payments question and a sales question at once, naming each clock' do
      expect { run(metrics: %w[net_payments total_sales]) }
        .to raise_error(Spree::Reporting::InvalidQuery,
                        /net_payments measures payments.*total_sales measures sales.*separate queries/m)
    end

    it 'refuses a payments metric grouped by a sales axis' do
      expect { run(metrics: %w[net_payments], dimensions: %w[product]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /cannot be grouped by/)
    end
  end

  describe 'the inventory family' do
    let(:variant) { spree_variants(:large_mug) }
    let(:stock_level) { variant.stock_levels.first }

    before do
      stock_level.stock_movements.create!(quantity: 40, kind: 'received')
      stock_level.stock_movements.create!(quantity: 10, kind: 'shipped')
    end

    def inventory(params)
      run({ time_range: { since: 2.days.ago.to_date.to_s, until: Date.current.to_s } }.merge(params))
    end

    it 'sums each movement kind on its own, since the kind carries direction' do
      result = inventory(metrics: %w[units_received units_shipped sell_through])
      expect(result.totals[:units_received][:value]).to eq(40)
      expect(result.totals[:units_shipped][:value]).to eq(10)
      expect(result.totals[:sell_through][:value]).to eq(25.0)
    end

    it 'breaks movement down by the variant that moved' do
      result = inventory(metrics: %w[units_received], dimensions: %w[moved_variant])
      expect(result.rows.first[:dimensions][:moved_variant]).to eq(variant.id)
    end

    it 'leaves another store\'s movements out' do
      other = spree_stock_locations(:shop).stock_level_or_create(spree_variants(:elsewhere))
      other.stock_movements.create!(quantity: 500, kind: 'received')

      expect(inventory(metrics: %w[units_received]).totals[:units_received][:value]).to eq(40)
    end
  end

  describe 'joins that are not one-to-one' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }
    let(:product) { order.line_items.first.variant.product }
    let!(:categories) { Array.new(2) { Spree::Category.create!(name: "Category #{SecureRandom.hex(3)}") }.each { |category| product.categories << category } }

    it 'keeps the totals on the base rows while grouping still fans out per category' do
      result = run(metrics: %w[net_sales units_sold], dimensions: %w[category])
      ungrouped = run(metrics: %w[net_sales units_sold])

      expect(result.rows.length).to eq(2)
      expect(result.totals[:units_sold][:value]).to eq(ungrouped.totals[:units_sold][:value])
      expect(result.totals[:net_sales][:value]).to eq(ungrouped.totals[:net_sales][:value])
    end

    it 'keeps a row whose optional association is missing, rather than dropping it' do
      # A digital order has no shipping address. An inner join would drop it
      # from the country breakdown while the Total still counted it, so the
      # rows would silently fail to add up.
      sell(:other_placed, completed_at: 2.days.ago).update_columns(ship_address_id: nil)

      grouped = run(metrics: %w[orders], dimensions: %w[country])
      ungrouped = run(metrics: %w[orders])

      expect(grouped.rows.sum { |row| row[:metrics][:orders][:value] }).
        to eq(ungrouped.totals[:orders][:value])
      expect(grouped.rows.map { |row| row[:dimensions][:country] }).to include(nil)
    end

    it 'counts a line item once when a filter matches it through several categories' do
      result = run(metrics: %w[units_sold],
                   filters: [{ dimension: 'category', op: 'in', value: categories.map(&:prefixed_id) }])
      expect(result.totals[:units_sold][:value]).to eq(order.line_items.sum(:quantity))
    end
  end

  describe 'customer filter' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }

    it 'resolves a prefixed customer id to the order email key' do
      customer = order.customer
      result = run(metrics: %w[orders], filters: [{ dimension: 'customer', op: 'eq', value: customer.prefixed_id }])
      expect(result.totals[:orders][:value]).to eq(1)
    end

    it 'accepts a customer with no orders in this store as an empty filter' do
      stranger = create_customer(email: 'stranger@example.com')
      result = run(metrics: %w[orders], filters: [{ dimension: 'customer', op: 'eq', value: stranger.prefixed_id }])
      expect(result.totals[:orders][:value]).to eq(0)
    end

    it 'keeps two accounts whose emails differ only by case apart in a ranking' do
      # MySQL's default collation compares case-insensitively, so its unique
      # index can't hold such accounts, and the case cannot arise there.
      skip 'the email index is case-insensitive on MySQL' if ActiveRecord::Base.connection.adapter_name.match?(/mysql/i)

      other = sell(:other_placed, completed_at: 2.days.ago)
      twin_email = order.customer.email.upcase
      other.customer.class.where(id: other.customer.id).update_all(email: twin_email)
      Spree::Order.where(id: other.id).update_all(email: twin_email)

      result = run(metrics: %w[orders], dimensions: %w[customer])
      hydration = Spree::Reporting::Hydration.new(result, store: store)
      ids = result.rows.to_h { |row| [row[:dimensions][:customer], hydration.value(:customer, row[:dimensions][:customer])[:id]] }

      expect(ids).to eq(order.email => order.customer.prefixed_id, twin_email => other.customer.prefixed_id)
    end

    it 'still accepts a plain email' do
      result = run(metrics: %w[orders], filters: [{ dimension: 'customer', op: 'eq', value: order.email }])
      expect(result.totals[:orders][:value]).to eq(1)
    end

    # An app may encrypt the column, deterministically so it can still be
    # grouped and looked up. SQL then only ever sees ciphertext.
    context 'when the app encrypts email' do
      let(:email_type) do
        Class.new(Spree::Order) do
          self.table_name = Spree::Order.table_name
          encrypts :email, deterministic: true, downcase: true
        end.type_for_attribute(:email)
      end

      before do
        Spree::Order.where(id: order.id).update_all(email: email_type.serialize(order.email))
        expect(Spree::Order.where(id: order.id).pick(:email)).not_to include('@')

        allow(Spree::Order).to receive(:type_for_attribute).and_call_original
        allow(Spree::Order).to receive(:type_for_attribute).with(:email).and_return(email_type)
      end

      it 'ranks customers by their decrypted email' do
        result = run(metrics: %w[orders], dimensions: %w[customer])
        value = Spree::Reporting::Hydration.new(result, store: store).value(:customer, result.rows.first[:dimensions][:customer])

        expect(value).to eq(id: order.customer.prefixed_id, label: order.customer.full_name.presence || order.customer.email,
                            meta: { email: order.customer.email })
      end

      it 'shows an email it cannot decrypt as stored rather than failing' do
        Spree::Order.where(id: order.id).update_all(email: 'legacy@example.com')
        result = run(metrics: %w[orders], dimensions: %w[customer])
        value = Spree::Reporting::Hydration.new(result, store: store).value(:customer, 'legacy@example.com')

        expect(value[:meta]).to eq(email: 'legacy@example.com')
      end

      it 'filters by a prefixed customer id' do
        result = run(metrics: %w[orders], filters: [{ dimension: 'customer', op: 'eq', value: order.customer.prefixed_id }])
        expect(result.totals[:orders][:value]).to eq(1)
      end

      it 'finds the customer whatever the casing of their own email' do
        Spree.user_class.where(id: order.customer.id).update_all(email: order.customer.email.upcase)
        result = run(metrics: %w[orders], dimensions: %w[customer])
        value = Spree::Reporting::Hydration.new(result, store: store).value(:customer, result.rows.first[:dimensions][:customer])

        expect(value[:id]).to eq(order.customer.prefixed_id)
      end

      it 'matches the plain address when the email cannot be encrypted' do
        Spree::Order.where(id: order.id).update_all(email: order.customer.email)
        allow(email_type).to receive(:serialize).and_raise(ActiveRecord::Encryption::Errors::Encryption)

        result = run(metrics: %w[orders], filters: [{ dimension: 'customer', op: 'eq', value: order.customer.prefixed_id }])
        expect(result.totals[:orders][:value]).to eq(1)
      end

      it 'still counts orders stored before encryption when filtering by customer' do
        legacy = sell(:other_placed, customer: order.customer, completed_at: 2.days.ago)
        Spree::Order.where(id: legacy.id).update_all(email: order.customer.email)

        result = run(metrics: %w[orders], filters: [{ dimension: 'customer', op: 'eq', value: order.customer.prefixed_id }])
        expect(result.totals[:orders][:value]).to eq(2)
      end
    end
  end

  describe '#required_subjects' do
    it 'includes order data plus every referenced member subject' do
      query = described_class.new(store: store, params: { metrics: %w[net_sales], dimensions: %w[product] })
      expect(query.required_subjects).to contain_exactly(Spree::Order, Spree::Product)

      query = described_class.new(store: store, params: { metrics: %w[orders] })
      expect(query.required_subjects).to contain_exactly(Spree::Order)
    end

    it 'gates a metric that exposes money living outside the order' do
      query = described_class.new(store: store, params: { metrics: %w[commission seller_payout] })
      expect(query.required_subjects).to contain_exactly(Spree::Order, Spree::CommissionLine, Spree::SellerTransfer)
    end
  end

  describe '#required_key_scopes' do
    it 'collects the key scopes of referenced members, including filters' do
      query = described_class.new(store: store, params: {
        metrics: %w[net_sales],
        dimensions: %w[product],
        filters: [{ dimension: 'category', op: 'eq', value: 'ctg_x' }]
      })
      expect(query.required_key_scopes).to contain_exactly('read_products', 'read_categories')

      query = described_class.new(store: store, params: { metrics: %w[orders], dimensions: %w[channel] })
      expect(query.required_key_scopes).to be_empty
    end

    it 'collects the key scope of a gated metric' do
      query = described_class.new(store: store, params: { metrics: %w[commission] })
      expect(query.required_key_scopes).to contain_exactly('read_commissions')
    end
  end

  describe 'execution' do
    context 'with no orders' do
      without_record_fixtures

      it 'returns zero totals and zero-filled day rows' do
        result = run(metrics: %w[total_sales orders average_order_value], dimensions: [{ name: 'completed_at', grain: 'day' }])

        expect(result.totals[:total_sales][:value]).to eq(0.0)
        expect(result.totals[:orders][:value]).to eq(0)
        expect(result.totals[:average_order_value][:value]).to eq(0.0)
        expect(result.rows.length).to eq(31) # default 30 days + today
        expect(result.rows).to all(satisfy { |row| row[:metrics][:orders][:value].zero? })
      end
    end

    context 'with completed orders' do
      # Distinct line item prices keep ranking expectations deterministic.
      let!(:order1) do
        sell(:placed, completed_at: 5.days.ago, item_total: 25, total: 125).tap do |order|
          order.line_items.first.update_columns(price: 25, pre_tax_amount: 25)
        end
      end
      let!(:order2) { sell(:other_placed, completed_at: 2.days.ago) }

      it 'computes whole-period totals' do
        result = run(metrics: %w[total_sales orders units_sold customers average_order_value])

        expected_gross = (order1.total + order2.total).to_f.round(2)
        expected_units = order1.line_items.sum(:quantity) + order2.line_items.sum(:quantity)

        expect(result.totals[:total_sales][:value]).to eq(expected_gross)
        expect(result.totals[:orders][:value]).to eq(2)
        expect(result.totals[:units_sold][:value]).to eq(expected_units)
        expect(result.totals[:customers][:value]).to eq(2)
        expect(result.totals[:average_order_value][:value]).to eq((expected_gross / 2).round(2))
      end

      it 'reports nil growth without a previous-period baseline' do
        result = run(metrics: %w[total_sales orders], compare: 'previous_period')

        expect(result.totals[:total_sales][:growth]).to be_nil
        expect(result.totals[:orders][:growth]).to be_nil
        expect(result.meta[:previous_time_range]).to be_present
      end

      it 'buckets day rows in order and fills empty days with zeros' do
        result = run(
          metrics: %w[total_sales orders units_sold],
          dimensions: [{ name: 'completed_at', grain: 'day' }],
          compare: 'previous_period'
        )

        expect(result.rows.length).to eq(31)
        day = result.rows.find { |row| row[:dimensions][:completed_at] == 5.days.ago.to_date.to_s }
        expect(day[:metrics][:orders][:value]).to eq(1)
        expect(day[:metrics][:total_sales][:value]).to eq(order1.total.to_f.round(2))
        expect(day[:metrics][:units_sold][:value]).to be > 0
        expect(day[:metrics].values).to all(have_key(:previous))
      end

      it 'respects an explicit time_range' do
        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'day' }],
                     time_range: { since: 7.days.ago.to_date.to_s, until: Time.current.to_date.to_s })

        expect(result.rows.length).to eq(8)
      end

      it 'filters by channel' do
        channel = Spree::Channel.create!(
          name: 'Wholesale', code: 'wholesale',
          store: store
        )
        sell(:third_placed, channel: channel, completed_at: 3.days.ago)

        result = run(metrics: %w[orders], filters: [{ dimension: 'channel', op: 'eq', value: channel.prefixed_id }])
        expect(result.totals[:orders][:value]).to eq(1)
      end

      it 'ranks customers by revenue with sort and limit' do
        result = run(metrics: %w[total_sales orders], dimensions: %w[customer], sort: '-total_sales', limit: 1)

        expect(result.rows.length).to eq(1)
        top_email = result.rows.first[:dimensions][:customer]
        top_order = [order1, order2].max_by(&:total)
        expect(top_email).to eq(top_order.email)
        expect(result.rows.first[:metrics][:orders][:value]).to eq(1)
      end

      it 'ranks products by net revenue with per-row growth' do
        result = run(metrics: %w[net_sales units_sold], dimensions: %w[product],
                     compare: 'previous_period', sort: '-net_sales', limit: 5)

        expect(result.rows).to be_present
        row = result.rows.first
        expect(row[:dimensions][:product]).to be_present
        expect(row[:metrics][:net_sales][:value]).to be > 0
        expect(row[:metrics][:units_sold][:value]).to be > 0
        expect(row[:metrics][:net_sales][:growth]).to be_nil # no previous-period sales
      end

      it 'ranks categories by net revenue' do
        category = Spree::Category.create!(name: 'Lamps')
        order1.products.each { |product| product.categories << category }

        result = run(metrics: %w[net_sales units_sold], dimensions: %w[category], sort: '-net_sales')

        expect(result.rows.first[:dimensions][:category]).to eq(category.id)
        expect(result.rows.first[:metrics][:units_sold][:value]).to be > 0
        # order2's products were never categorised, so they group under the
        # NULL key rather than dropping out of the breakdown entirely.
        expect(result.rows.map { |row| row[:dimensions][:category] }).to include(nil)
      end

      it 'groups by payment status without a lookup' do
        result = run(metrics: %w[orders], dimensions: %w[payment_status])
        expect(result.rows.sum { |row| row[:metrics][:orders][:value] }).to eq(2)
      end
    end

    context 'with orders in both periods' do
      let!(:recent_order) { spree_orders(:placed).tap { |order| order.update!(completed_at: 5.days.ago) } }
      let!(:older_order) { spree_orders(:other_placed).tap { |order| order.update!(completed_at: 35.days.ago) } }

      it 'computes numeric growth against the previous period' do
        result = run(metrics: %w[total_sales orders], compare: 'previous_period')

        expect(result.totals[:orders][:previous]).to eq(1)
        expect(result.totals[:total_sales][:growth]).to be_a(Numeric)
      end

      it 'aligns previous buckets when a value dimension sits beside the time dimension' do
        # Exactly one range length (31 days) before recent_order — without
        # zero-filled buckets only the observed keys can carry a previous value.
        spree_orders(:third_placed).tap { |order| order.update!(completed_at: 36.days.ago) }
        result = run(metrics: %w[orders],
                     dimensions: [{ name: 'completed_at', grain: 'day' }, 'channel'],
                     compare: 'previous_period')

        row = result.rows.find { |r| r[:dimensions][:completed_at] == 5.days.ago.to_date.to_s }
        expect(row[:metrics][:orders][:previous]).to eq(1)
      end

      it 'aligns previous-period day buckets by range offset' do
        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'day' }],
                     compare: 'previous_period')

        aligned = result.rows.find { |row| row[:metrics][:orders][:previous].to_i == 1 }
        expect(aligned).to be_present
      end
    end

    context 'with a canceled order' do
      let!(:order) { sell(:placed, completed_at: 3.days.ago) }
      let!(:canceled) { sell(:other_placed, completed_at: 2.days.ago) }

      before { canceled.update_columns(status: 'canceled') }

      it 'counts only what stayed sold on both bases' do
        result = run(metrics: %w[total_sales orders units_sold])
        expect(result.totals[:orders][:value]).to eq(1)
        expect(result.totals[:total_sales][:value]).to eq(order.total.to_f.round(2))
        expect(result.totals[:units_sold][:value]).to eq(order.line_items.sum(:quantity))
      end
    end

    context 'with buckets that do not divide the range evenly' do
      # Aug 5 – Sep 3 is 30 days: the first week bucket starts Aug 3, before
      # the range. Its counterpart must be the previous period's first bucket,
      # not that Monday shifted back 30 days (which falls outside the window).
      let!(:recent_order) { spree_orders(:placed).tap { |order| order.update!(completed_at: '2026-08-06 12:00'.in_time_zone) } }
      let!(:previous_order) { spree_orders(:other_placed).tap { |order| order.update!(completed_at: '2026-07-07 12:00'.in_time_zone) } }

      it 'pairs week buckets by position so no counterpart falls outside the previous period' do
        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'week' }],
                     compare: 'previous_period', time_range: { since: '2026-08-05', until: '2026-09-03' })

        bucket = result.rows.find { |row| row[:dimensions][:completed_at] == '2026-08-03' }
        expect(bucket[:metrics][:orders][:value]).to eq(1)
        expect(bucket[:metrics][:orders][:previous]).to eq(1)
      end

      it 'pairs month buckets by position on a rolling range that starts on the 1st' do
        # Sep 1 – Oct 1 is 31 days, so the previous period is Aug 1 – Aug 31:
        # September must compare with August, never with a July outside it.
        spree_orders(:third_placed).tap { |order| order.update!(completed_at: '2026-09-15 12:00'.in_time_zone) }
        spree_orders(:placed).tap { |order| order.update!(completed_at: '2026-08-15 12:00'.in_time_zone) }

        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'month' }],
                     compare: 'previous_period', time_range: { since: '2026-09-01', until: '2026-10-01' })

        august_orders = store.orders.complete.where(completed_at: '2026-08-01'.in_time_zone..'2026-08-31'.in_time_zone.end_of_day).count
        september = result.rows.find { |row| row[:dimensions][:completed_at] == '2026-09-01' }
        expect(september[:metrics][:orders][:value]).to eq(1)
        expect(september[:metrics][:orders][:previous]).to eq(august_orders)
        expect(august_orders).to be_positive
      end
    end

    context 'when the two periods yield different bucket counts' do
      # Aug 2 – Aug 31 spans six week buckets (the first starts Jul 27, before
      # the range); the previous period, Jul 3 – Aug 1, spans five. Pairing
      # runs from the start, and the trailing bucket with no counterpart must
      # not wrap around to the newest previous one.
      let!(:recent_order) { spree_orders(:placed).tap { |order| order.update!(completed_at: '2026-08-04 12:00'.in_time_zone) } }
      let!(:previous_order) { spree_orders(:other_placed).tap { |order| order.update!(completed_at: '2026-07-07 12:00'.in_time_zone) } }

      it 'pairs from the start and leaves the trailing bucket unpaired' do
        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'week' }],
                     compare: 'previous_period', time_range: { since: '2026-08-02', until: '2026-08-31' })

        paired = result.rows.find { |row| row[:dimensions][:completed_at] == '2026-08-03' }
        expect(paired[:metrics][:orders][:value]).to eq(1)
        expect(paired[:metrics][:orders][:previous]).to eq(1)

        trailing = result.rows.find { |row| row[:dimensions][:completed_at] == '2026-08-31' }
        expect(trailing[:metrics][:orders][:previous]).to eq(0)
      end
    end

    context 'with a quarter-to-date style range at month grain' do
      # Range: the 1st of the month before last → today, spanning three
      # calendar months. Each month bucket must compare with the month three
      # back, never with a neighbour. Frozen on the last day of a quarter,
      # where the range is three whole months and a plain day shift would
      # start the previous period on March 31.
      around { |example| travel_to(Time.zone.parse('2026-09-30 12:00')) { example.run } }

      let(:from) { 2.months.ago.beginning_of_month.to_date }
      let!(:recent_order) { spree_orders(:placed).tap { |order| order.update!(completed_at: (from + 45).in_time_zone.change(hour: 12)) } }
      let!(:previous_order) do
        spree_orders(:other_placed).tap { |order| order.update!(completed_at: ((from + 45) << 3).in_time_zone.change(hour: 12)) }
      end

      it 'compares each month with the month one period earlier, never a neighbour' do
        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'month' }],
                     compare: 'previous_period', time_range: { since: from.to_s, until: Date.current.to_s })

        bucket = result.rows.find { |row| row[:dimensions][:completed_at] == (from + 45).beginning_of_month.to_s }
        expect(bucket[:metrics][:orders][:value]).to eq(1)
        expect(bucket[:metrics][:orders][:previous]).to eq(1)
      end
    end

    context 'with a range that is not whole weeks' do
      let!(:recent_order) { spree_orders(:placed).tap { |order| order.update!(completed_at: 3.days.ago) } }
      let!(:previous_order) { spree_orders(:other_placed).tap { |order| order.update!(completed_at: 10.days.ago) } }

      it 'aligns week buckets by the exact range length snapped to the week start' do
        result = run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'week' }],
                     compare: 'previous_period',
                     time_range: { since: 6.days.ago.to_date.to_s, until: Date.current.to_s })

        bucket = result.rows.find { |row| row[:dimensions][:completed_at] == 3.days.ago.to_date.beginning_of_week.to_s }
        expect(bucket[:metrics][:orders][:previous]).to eq(1)
      end
    end

    context 'scoping' do
      # Only the stored store_id / currency columns matter for scoping.
      let!(:foreign_order) do
        sell(:placed, completed_at: 3.days.ago).tap { |order| order.update_columns(store_id: spree_stores(:other).id) }
      end
      let!(:other_currency_order) { sell(:other_placed, completed_at: 3.days.ago, currency: 'EUR') }

      it 'never counts other stores or other currencies' do
        result = run(metrics: %w[orders total_sales])
        expect(result.totals[:orders][:value]).to eq(0)
      end

      it 'reports the requested currency' do
        result = run(metrics: %w[orders], currency: 'EUR')
        expect(result.totals[:orders][:value]).to eq(1)
        expect(result.meta[:currency]).to eq('EUR')
      end
    end
  end

  describe 'metric filters' do
    let!(:sold) { spree_orders(:placed).tap { |order| order.update!(completed_at: 3.days.ago) } }

    it 'filters grouped rows on an aggregate value' do
      result = run(metrics: %w[units_sold], dimensions: %w[product],
                   metric_filters: [{ metric: 'units_sold', op: 'gte', value: 1 }])

      expect(result.rows).to be_present
      expect(result.rows.map { |row| row[:metrics][:units_sold][:value] }).to all(be >= 1)
    end

    it 'excludes rows below the threshold' do
      result = run(metrics: %w[units_sold], dimensions: %w[product],
                   metric_filters: [{ metric: 'units_sold', op: 'gt', value: 10_000 }])

      expect(result.rows).to be_empty
    end

    it 'leaves the ungrouped total as the period figure' do
      filtered = run(metrics: %w[units_sold], dimensions: %w[product],
                     metric_filters: [{ metric: 'units_sold', op: 'gt', value: 10_000 }])
      unfiltered = run(metrics: %w[units_sold], dimensions: %w[product])

      expect(filtered.rows).to be_empty
      expect(filtered.totals[:units_sold][:value]).to eq(unfiltered.totals[:units_sold][:value])
      expect(filtered.totals[:units_sold][:value]).to be > 0
    end

    it 'rejects a metric the query does not request' do
      expect { run(metrics: %w[orders], metric_filters: [{ metric: 'units_sold', op: 'eq', value: 0 }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /only reference a requested metric/)
    end

    it 'rejects a derived metric, naming its components' do
      expect do
        run(metrics: %w[average_order_value],
            metric_filters: [{ metric: 'average_order_value', op: 'gt', value: 1 }])
      end.to raise_error(Spree::Reporting::InvalidQuery, /derived metric.*total_sales/m)
    end

    it 'rejects a non-numeric value' do
      expect { run(metrics: %w[orders], metric_filters: [{ metric: 'orders', op: 'gt', value: 'lots' }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /numeric/)
    end

    it 'rejects an unknown op' do
      expect { run(metrics: %w[orders], metric_filters: [{ metric: 'orders', op: 'like', value: 1 }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /invalid metric filter op/)
    end

    # The value is the one piece of request data interpolated into the
    # statement as a number, so a non-finite one must be refused rather than
    # rendered as the bare token `Infinity`.
    it 'rejects a non-finite value' do
      expect { run(metrics: %w[orders], metric_filters: [{ metric: 'orders', op: 'gt', value: 'Infinity' }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /numeric/)
    end

    # Written into the query digit by digit, a huge exponent takes all the memory.
    it 'keeps a value with a huge exponent short' do
      query = described_class.new(store: store, params: { metrics: %w[orders], metric_filters: [{ metric: 'orders', op: 'lt', value: '1e100000' }] })

      expect(query.metric_filters.sole[:value].to_s('F').length).to be < 1100
    end
  end

  describe 'include_empty' do
    without_record_fixtures

    let!(:order) do
      Spree::Order.create!(store: store, email: 'buyer@example.com', status: 'placed', completed_at: 3.days.ago)
    end
    let(:sold) { new_product('Sold') }
    let!(:never_sold) { new_product('Never Sold') }

    def new_product(name)
      Spree::Product.create!(name: name, status: 'active', store: store, track_inventory: false)
    end

    before { Spree::LineItem.create!(order: order, variant: sold.default_variant, price: 10, quantity: 1) }

    # The bestseller must be absent, not merely present-and-zero: HAVING drops
    # it from the grouped SQL, and merging the population back in would
    # otherwise reintroduce it as a zero and call it unsold.
    it 'answers which products never sold' do
      result = run(metrics: %w[units_sold],
                   dimensions: [{ name: 'product', include_empty: true }],
                   metric_filters: [{ metric: 'units_sold', op: 'eq', value: 0 }])

      ids = result.rows.map { |row| row[:dimensions][:product] }
      expect(ids).to include(never_sold.id)
      expect(ids).not_to include(sold.id)
      expect(result.rows.map { |row| row[:metrics][:units_sold][:value] }).to all(eq(0))
    end

    it 'omits the unsold product without it' do
      result = run(metrics: %w[units_sold], dimensions: %w[product])

      expect(result.rows.map { |row| row[:dimensions][:product] }).not_to include(never_sold.id)
    end

    it 'lists every unsold product, not just the first page' do
      %w[Lamp Chair Table].each { |name| new_product(name) }

      result = run(metrics: %w[units_sold],
                   dimensions: [{ name: 'product', include_empty: true }],
                   sort: '-units_sold',
                   metric_filters: [{ metric: 'units_sold', op: 'eq', value: 0 }])

      # Four unsold products exist; a pushed-down LIMIT would have cut the
      # population merge before they were all in.
      expect(result.rows.size).to eq(4)
    end

    # The filter narrows what sold, not which products exist, so answering
    # would list every unsold product in the store rather than every unsold
    # product in that category.
    it 'refuses a filter on another dimension' do
      category = Spree::Category.create!(name: 'Lamps', store: store)

      expect do
        run(metrics: %w[units_sold],
            dimensions: [{ name: 'product', include_empty: true }],
            filters: [{ dimension: 'category', op: 'eq', value: category.prefixed_id }])
      end.to raise_error(Spree::Reporting::InvalidQuery, /cannot be combined with a filter on category/)
    end

    it 'refuses a dimension with no population to draw from' do
      expect { run(metrics: %w[orders], dimensions: [{ name: 'payment_status', include_empty: true }]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /does not support include_empty/)
    end

    it 'refuses more than one dimension' do
      expect do
        run(metrics: %w[units_sold], dimensions: [{ name: 'product', include_empty: true }, 'category'])
      end.to raise_error(Spree::Reporting::InvalidQuery, /exactly one dimension/)
    end
  end

  describe 'the hour grain' do
    # Pinned to midday: `3.hours.ago` run between midnight and 03:00 falls on
    # the previous day, which the `today` preset would then exclude.
    let(:midday) { Time.current.in_time_zone(store.preferred_timezone).change(hour: 12) }
    let!(:order) { sell(:placed, completed_at: midday) }

    it 'buckets sales by hour in the store timezone' do
      result = travel_to(midday + 1.hour) do
        run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'hour' }],
            time_range: { preset: 'today' })
      end

      expect(result.rows).to be_present
      expect(result.rows.first[:dimensions][:completed_at]).to match(/\A\d{4}-\d{2}-\d{2} \d{2}:00:00\z/)
      expect(result.rows.sum { |row| row[:metrics][:orders][:value] }).to eq(1)
    end

    it 'refuses a range too wide to chart hourly, naming a coarser grain' do
      expect do
        run(metrics: %w[orders], dimensions: [{ name: 'completed_at', grain: 'hour' }],
            time_range: { preset: 'last_12_months' })
      end.to raise_error(Spree::Reporting::InvalidQuery, /hour grain.*coarser grain.*day/m)
    end
  end

  describe 'year-over-year comparison' do
    let!(:this_year) { sell(:placed, completed_at: 2.days.ago) }
    let!(:last_year) { sell(:other_placed, completed_at: 2.days.ago - 1.year) }

    it 'compares against the same range a calendar year earlier' do
      result = run(metrics: %w[orders], time_range: { preset: 'last_7_days' }, compare: 'previous_year')

      expect(result.totals[:orders][:value]).to eq(1)
      expect(result.totals[:orders][:previous]).to eq(1)
      expect(result.meta[:previous_time_range].first.year).to eq(result.meta[:time_range].first.year - 1)
    end

    it 'rejects an unknown compare mode' do
      expect { run(metrics: %w[orders], compare: 'previous_decade') }
        .to raise_error(Spree::Reporting::InvalidQuery, /invalid compare mode/)
    end
  end

  describe 'lifetime metrics' do
    let(:customer) { create_customer(email: 'repeat@example.com') }
    let!(:old_order) do
      spree_orders(:placed).tap { |order| order.update!(customer: customer, email: customer.email, completed_at: 300.days.ago) }
    end
    let!(:recent_order) do
      spree_orders(:other_placed).tap { |order| order.update!(customer: customer, email: customer.email, completed_at: 2.days.ago) }
    end

    it 'counts history outside the report range' do
      result = run(metrics: %w[orders_lifetime], dimensions: %w[customer],
                   time_range: { preset: 'last_7_days' })

      expect(result.rows).to be_present
      expect(result.rows.map { |r| r[:metrics][:orders_lifetime][:value] }).to include(2)
    end

    # MIN() over the period would report one arbitrary customer's history as
    # though it were the store's.
    it 'reports no dimensionless total for a lifetime metric' do
      result = run(metrics: %w[orders_lifetime], dimensions: %w[customer],
                   time_range: { preset: 'last_7_days' })

      expect(result.totals[:orders_lifetime][:value]).to be_nil
    end

    it 'refuses to report a lifetime figure ungrouped' do
      expect { run(metrics: %w[customer_lifetime_value]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /grouped by customer/)
    end
  end

  describe 'the carts family' do
    without_record_fixtures

    let!(:abandoned) do
      Spree::Cart.create!(currency: 'USD', store: store).tap do |cart|
        cart.update_columns(created_at: 3.days.ago, updated_at: 3.days.ago, total: 50)
      end
    end
    let!(:active) do
      Spree::Cart.create!(currency: 'USD', store: store).tap { |cart| cart.update_columns(created_at: 2.days.ago, total: 20) }
    end

    it 'counts started and abandoned carts, and what the abandoned ones were worth' do
      result = run(metrics: %w[carts_started carts_abandoned abandoned_value])

      expect(result.totals[:carts_started][:value]).to eq(2)
      expect(result.totals[:carts_abandoned][:value]).to eq(1)
      expect(result.totals[:abandoned_value][:value]).to eq(50.0)
    end

    it 'reads the store preference for the quiet window' do
      allow(store).to receive(:preferred_abandoned_cart_after_hours).and_return(24 * 10)

      expect(run(metrics: %w[carts_abandoned]).totals[:carts_abandoned][:value]).to eq(0)
    end

    it 'counts the carts the back office lists as abandoned' do
      expect(run(metrics: %w[carts_abandoned]).totals[:carts_abandoned][:value]).
        to eq(Spree::Cart.for_store(store).abandoned.count)
    end

    it 'counts a cart checked out across several sellers as one conversion' do
      split = Spree::Cart.create!(
        currency: 'USD',
        store: store
      ).tap { |cart| cart.update_columns(created_at: 2.days.ago, completed_at: 2.days.ago) }
      group = Spree::OrderGroup.create!(store: store, cart: split, currency: 'USD')
      2.times do
        Spree::Order.create!(store: store, email: 'buyer@example.com', status: 'placed', completed_at: 2.days.ago, order_group: group)
      end

      result = run(metrics: %w[carts_started carts_converted])

      expect(result.totals[:carts_started][:value]).to eq(3)
      expect(result.totals[:carts_converted][:value]).to eq(1)
    end

    it 'breaks carts down by status' do
      rows = run(metrics: %w[carts_started], dimensions: %w[cart_status]).rows
      statuses = rows.to_h { |row| [row[:dimensions][:cart_status], row[:metrics][:carts_started][:value]] }

      expect(statuses['abandoned']).to eq(1)
      expect(statuses['active']).to eq(1)
    end

    # Measuring the cutoff from now rather than from each period's own end
    # would make every unconverted cart in the comparison window abandoned.
    it 'judges the comparison period by its own clock' do
      result = run(metrics: %w[carts_abandoned], time_range: { preset: 'last_7_days' },
                   compare: 'previous_period')

      expect(result.totals[:carts_abandoned][:value]).to eq(1)
      expect(result.totals[:carts_abandoned][:previous]).to eq(0)
    end

    it 'refuses to report carts beside sales' do
      expect { run(metrics: %w[carts_started total_sales]) }
        .to raise_error(Spree::Reporting::InvalidQuery, /carts.*sales.*separate queries/m)
    end
  end

  describe 'promotion attribution' do
    let!(:order) { sell(:placed, completed_at: 3.days.ago) }
    let!(:promotion) do
      Spree::Promotion.create!(
        code: "CODE-#{SecureRandom.hex(3)}",
        starts_at: 1.hour.ago,
        store: store,
        name: 'Spring Sale'
      )
    end
    let!(:discount) do
      Spree::Discount.create!(order: order, line_item: order.line_items.first, promotion: promotion,
                              kind: 'promotion', label: 'Spring Sale', amount: -5, code: 'SPRING')
    end

    it 'reports discount money per promotion as a positive amount' do
      result = run(metrics: %w[promotion_discounts], dimensions: %w[promotion])

      expect(result.rows.first[:dimensions][:promotion]).to eq(promotion.id)
      expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)
    end

    # The ungrouped totals query carries no dimension joins (Decision 13), so a
    # metric reading a joined column would fail to compile there.
    it 'totals discount money without the grouping join' do
      result = run(metrics: %w[promotion_discounts])

      expect(result.totals[:promotion_discounts][:value]).to eq(5.0)
    end

    # Only the promotion dimensions join the discount rows. Grouped by
    # anything else, the joined aggregate named a table missing from the FROM
    # clause and the query failed outright.
    it 'breaks discounts down by a dimension that does not join them' do
      result = run(metrics: %w[promotion_discounts], dimensions: %w[product])

      expect(result.rows.size).to eq(1)
      expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)
      expect(result.totals[:promotion_discounts][:value]).to eq(5.0)
    end

    it 'sorts and filters discounts grouped by a dimension that does not join them' do
      result = run(metrics: %w[promotion_discounts net_sales], dimensions: %w[product],
                   sort: '-promotion_discounts', limit: 5,
                   metric_filters: [{ metric: 'promotion_discounts', op: 'gt', value: 0 }])

      expect(result.rows.size).to eq(1)
      expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)
    end

    context 'with a line carrying two promotions' do
      let!(:second) do
        Spree::Promotion.create!(
          code: "CODE-#{SecureRandom.hex(3)}",
          starts_at: 1.hour.ago,
          store: store,
          name: 'Summer Sale'
        )
      end

      before do
        Spree::Discount.create!(order: order, line_item: order.line_items.first, promotion: second,
                                kind: 'promotion', label: 'Summer Sale', amount: -2)
      end

      it 'credits the line its combined discount once when grouped by product' do
        result = run(metrics: %w[promotion_discounts], dimensions: %w[product])

        expect(result.rows.size).to eq(1)
        expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(7.0)
        expect(result.totals[:promotion_discounts][:value]).to eq(7.0)
      end

      # Filtered to one promotion, the line must contribute only that
      # promotion's money, not the line's combined discount.
      it 'counts only the filtered promotion when grouped by product' do
        result = run(metrics: %w[promotion_discounts], dimensions: %w[product],
                     filters: [{ dimension: 'promotion', op: 'eq', value: promotion.prefixed_id }])

        expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)
        expect(result.totals[:promotion_discounts][:value]).to eq(5.0)
      end

      # A quoted `?` inside the discount subquery used to be counted as a bind
      # placeholder for the HAVING value, and the statement was refused.
      it 'filters on discount money while filtered by a code containing a question mark' do
        Spree::Discount.where(promotion: promotion).update_all(code: 'SAVE?10')

        result = run(metrics: %w[promotion_discounts], dimensions: %w[product],
                     filters: [{ dimension: 'coupon_code', op: 'eq', value: 'SAVE?10' }],
                     metric_filters: [{ metric: 'promotion_discounts', op: 'gte', value: 1 }])

        expect(result.rows.size).to eq(1)
        expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)

        excluded = run(metrics: %w[promotion_discounts], dimensions: %w[product],
                       filters: [{ dimension: 'coupon_code', op: 'eq', value: 'SAVE?10' }],
                       metric_filters: [{ metric: 'promotion_discounts', op: 'gt', value: 5 }])

        expect(excluded.rows).to be_empty
      end

      it 'reports only the filtered promotion when grouped by promotion' do
        result = run(metrics: %w[promotion_discounts], dimensions: %w[promotion],
                     filters: [{ dimension: 'promotion', op: 'eq', value: promotion.prefixed_id }])

        expect(result.rows.map { |row| row[:dimensions][:promotion] }).to eq([promotion.id])
        expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)
        expect(result.totals[:promotion_discounts][:value]).to eq(5.0)
      end

      # The product dimension joins the variant, the first hop of the category
      # path; the category's own table must not be assumed joined from that.
      it 'filters by category while grouped by product' do
        category = Spree::Category.create!(name: 'Lamps')
        order.line_items.first.product.categories << category

        result = run(metrics: %w[promotion_discounts net_sales], dimensions: %w[product],
                     filters: [{ dimension: 'category', op: 'eq', value: category.prefixed_id }])

        expect(result.rows.size).to eq(1)
        expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(7.0)
      end

      # A filter dimension joining past the discount rows names a table the
      # per-line subquery never reads, so it narrows through the outer
      # query's id filter instead of inside the subquery.
      it 'filters by a dimension that joins past the discount rows' do
        registry = Spree::Reporting::Registry.new
        Spree::Reporting::DefaultVocabulary.install(registry)
        registry.dimension :promotion_name, base: :line_items,
                                            column: '%{promotions}.name',
                                            joins: [{ promotion_discounts: :promotion }]
        query = described_class.new(store: store, registry: registry,
                                    params: { metrics: %w[promotion_discounts],
                                              filters: [{ dimension: 'promotion_name', op: 'eq', value: 'Spring Sale' }] })

        expect(query.execute.totals[:promotion_discounts][:value]).to eq(7.0)
      end

      it 'counts only the filtered code in the dimensionless total' do
        result = run(metrics: %w[promotion_discounts], filters: [{ dimension: 'coupon_code', op: 'eq', value: 'SPRING' }])

        expect(result.totals[:promotion_discounts][:value]).to eq(5.0)
      end
    end

    it 'breaks discounts down by the redeemed code' do
      result = run(metrics: %w[promotion_discounts], dimensions: %w[coupon_code])

      expect(result.rows.first[:dimensions][:coupon_code]).to eq('SPRING')
      expect(result.rows.first[:metrics][:promotion_discounts][:value]).to eq(5.0)
    end

    it 'attributes revenue to the promotion that discounted it' do
      result = run(metrics: %w[net_sales], dimensions: %w[promotion])

      expect(result.rows.first[:metrics][:net_sales][:value]).to be > 0
    end

    # A per-line subquery would credit each promotion with the line's combined
    # discount, so the two rows would sum to double what was taken off.
    it 'splits a line carrying two promotions between them' do
      second = Spree::Promotion.create!(
        code: "CODE-#{SecureRandom.hex(3)}",
        starts_at: 1.hour.ago,
        store: store,
        name: 'Summer Sale'
      )
      Spree::Discount.create!(order: order, line_item: order.line_items.first, promotion: second,
                              kind: 'promotion', label: 'Summer Sale', amount: -2)

      result = run(metrics: %w[promotion_discounts], dimensions: %w[promotion])

      by_promotion = result.rows.to_h { |row| [row[:dimensions][:promotion], row[:metrics][:promotion_discounts][:value]] }
      expect(by_promotion[promotion.id]).to eq(5.0)
      expect(by_promotion[second.id]).to eq(2.0)
      expect(result.totals[:promotion_discounts][:value]).to eq(7.0)
    end

    it 'counts only checkouts that actually used a promotion' do
      sell(:other_placed, completed_at: 2.days.ago)

      expect(run(metrics: %w[promotion_redemptions]).totals[:promotion_redemptions][:value]).to eq(1)
    end
  end

  describe 'for one seller' do
    let(:seller) { spree_sellers(:northwind) }

    def run_for_seller(metrics)
      described_class.new(store: store, seller: seller, params: { metrics: metrics }).execute
    end

    it "counts only that seller's orders and lines" do
      mine = sell(:placed, completed_at: 1.day.ago, seller: seller)
      sell(:other_placed, completed_at: 1.day.ago)

      totals = run_for_seller(%w[orders units_sold]).totals

      expect(totals[:orders][:value]).to eq(1)
      expect(totals[:units_sold][:value]).to eq(mine.line_items.sum(:quantity))
    end

    it 'refuses a metric whose rows belong to no seller' do
      expect { run_for_seller(%w[carts_started]) }.
        to raise_error(Spree::Reporting::InvalidQuery, /carts_started cannot be reported for one seller/)
    end

    it 'refuses a metric that looks across everything a customer bought' do
      params = { metrics: %w[customer_lifetime_value], dimensions: %w[customer] }

      expect { described_class.new(store: store, seller: seller, params: params) }.
        to raise_error(Spree::Reporting::InvalidQuery, /customer_lifetime_value cannot be reported/)
    end

    it 'refuses an adapter that does not limit its figures to a seller' do
      query = described_class.new(store: store, seller: seller, params: { metrics: %w[orders] })

      expect { query.execute(adapter: Class.new(Spree::Reporting::Adapters::Base).new) }.
        to raise_error(Spree::Reporting::InvalidQuery, /cannot report on one seller/)
    end
  end
end
