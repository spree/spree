require 'spec_helper'

RSpec.describe Spree::SampleData::SellerOrders do
  let(:store) { @default_store }
  let(:seller) { Spree.seller_create_workflow.call(store: store, attributes: { name: 'Sample seller', status: 'approved' }).value }

  before { store.commission_rates.where(enabled: true).update_all(enabled: false) }

  it 'gives the seller orders whose fee, earning and refund agree' do
    orders = Spree::Events.disable { described_class.call(seller: seller).value }

    expect(orders).to all(have_attributes(seller: seller, payment_status: a_string_matching(/paid|refunded/)))
    expect(orders.map(&:fulfillment_status)).to eq((['fulfilled'] * 8) + (['unfulfilled'] * 2))
    orders.each { |order| expect(order.commission_total).to eq(order.total * BigDecimal('0.15')) }

    earnings = seller.seller_transfers.earnings.includes(:order)
    expect(earnings.size).to eq(8)
    earnings.each { |earning| expect(earning.amount).to eq(earning.order.total - earning.order.commission_total) }

    refund = Spree::Refund.find_by!(order: orders)
    expect(seller.seller_transfers.reversals_only.sum(:amount)).to eq(-refund.amount * BigDecimal('0.85'))

    expect(seller.seller_payouts.order(:id).map(&:status)).to eq(%w[completed pending])
    expect(Spree::Return.where(order: orders).pluck(:status)).to contain_exactly('refunded', 'requested')
    expect(Spree::Claim.where(order: orders).pluck(:status)).to eq(['open'])
  end

  it 'loads on a store that reviews no listings and holds small payouts back' do
    stub_store_preferences(store, auto_approve_seller_products: true, default_minimum_payout_amount: 10_000)

    orders = Spree::Events.disable { described_class.call(seller: seller).value }

    expect(orders.size).to eq(10)
    expect(seller.products.pluck(:status).uniq).to eq(['active'])
    expect(seller.seller_payouts).to be_empty
  end

  it 'creates nothing on a store that does not sell where the sample orders ship' do
    store.default_market.update!(country_codes: ['DE'])

    result = described_class.call(seller: seller)

    expect(result).to be_failure
    expect(result.error.to_s).to include('default market does not serve')
    expect(seller.products).to be_empty
  end

  it 'creates nothing where sellers are paid through a payment provider' do
    allow_any_instance_of(Spree::Store).to receive(:payout_provider_class).and_return(Class.new(Spree::PayoutProvider::Base))

    expect(described_class.call(seller: seller)).to be_failure
    expect(seller.products).to be_empty
  end

  it 'leaves nothing behind when it fails, so it can be repeated' do
    allow(Spree.seller_transfer_create_workflow).to receive(:call).and_return(Spree::ServiceModule::Result.new(false, nil, 'no'))

    expect { Spree::Events.disable { described_class.call(seller: seller) } }.to raise_error(/sample data/)
    expect(Spree::Order.where(seller_id: seller.id)).to be_empty
    expect(Spree::Product.where(seller_id: seller.id)).to be_empty
  end

  it 'goes without a return the store would refuse' do
    # Other specs clear every hook, this one included.
    Spree.hooks.register('returns.create.validate', 'Spree::Returns::EligibilityValidator')
    store.default_market.update!(preferred_return_window_days: 1)

    orders = Spree::Events.disable { described_class.call(seller: seller).value }

    expect(Spree::Return.where(order: orders)).to be_empty
    expect(Spree::Claim.where(order: orders).count).to eq(1)
  end

  it 'fails when a return is refused after it was saved' do
    handler = Spree.hooks.register('returns.create.after_create') { |workflow| workflow.reject!('no') }

    expect { Spree::Events.disable { described_class.call(seller: seller) } }.to raise_error(/sample data/)
    expect(Spree::Return.joins(:order).where(spree_orders: { seller_id: seller.id })).to be_empty
  ensure
    Spree.hooks.unregister('returns.create.after_create', handler)
  end

  it 'fails when a return cannot be opened for any other reason' do
    allow_any_instance_of(Spree::Return).to receive(:calculate_tax!).and_raise(Spree::Tax::ProviderError, 'offline')

    expect { Spree::Events.disable { described_class.call(seller: seller) } }.to raise_error(/sample data/)
    expect(Spree::Return.joins(:order).where(spree_orders: { seller_id: seller.id })).to be_empty
  end
end
