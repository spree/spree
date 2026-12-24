require 'spec_helper'

RSpec.describe Spree::SellerPayouts::SweepSellerJob do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }

  def earn(amount, seller: nil, currency: 'USD')
    owner = seller || self.seller
    Spree::SellerTransfer.create!(
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      status: 'completed',
      seller: owner,
      currency: currency,
      amount: amount,
      order: Spree::Order.create!(email: 'buyer@example.com', store: owner.store, seller: owner, currency: currency)
    )
  end

  it 'settles a seller who is owed money' do
    earn(40)

    expect { described_class.perform_now(seller.id) }.to change { Spree::SellerPayout.count }.by(1)
  end

  it "settles a seller in the seller's own store" do
    other_seller = Spree::Seller.create!(
      name: 'Seller 1',
      status: 'approved',
      terms_accepted_at: Time.current,
      store: spree_stores(:other)
    )
    earn(40, seller: other_seller)
    settled_in = []
    allow(Spree.seller_payout_sweep_workflow).to receive(:call) { settled_in << Spree::Current.store }

    described_class.perform_now(other_seller.id)

    expect(settled_in).to eq([other_seller.store])
  end

  it 'leaves a seller who has earned nothing' do
    expect { described_class.perform_now(seller.id) }.not_to change { Spree::SellerPayout.count }
  end

  # The operator settles these by hand, so nothing schedules them.
  it 'never settles a seller on a manual schedule' do
    seller.update!(payouts_schedule_interval: 'manual')
    earn(40)

    expect { described_class.perform_now(seller.id) }.not_to change { Spree::SellerPayout.count }
  end

  it 'settles each currency a seller is owed in separately' do
    earn(40)
    earn(30, currency: 'EUR')

    described_class.perform_now(seller.id)

    expect(seller.seller_payouts.pluck(:currency, :amount)).to contain_exactly(['USD', 40], ['EUR', 30])
  end

  # A failed payout released its earnings back to the next sweep, so counting
  # it as a settlement would block the retry it exists to allow.
  it 'retries a seller whose last settlement failed' do
    earn(40)
    Spree::SellerPayout.create!(
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      currency: 'USD',
      status: 'failed',
      amount: 0
    )

    expect { described_class.perform_now(seller.id) }.
      to change { Spree::SellerPayout.where(status: 'pending').count }.by(1)
  end

  it 'still waits when the last settlement went out' do
    earn(40)
    Spree::SellerPayout.create!(
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      currency: 'USD',
      status: 'completed',
      amount: 40
    )

    expect { described_class.perform_now(seller.id) }.not_to change { Spree::SellerPayout.count }
  end

  # A seller can be deleted between the fan-out and the job running.
  it 'does nothing for a seller that has gone' do
    expect { described_class.perform_now(-1) }.not_to raise_error
  end

  # Confirming an earning is the transfer level's business, on its own
  # schedule — see Spree::SellerTransfers::ExecutePendingDueJob.
  it 'leaves an unconfirmed earning to the job that owns it' do
    Spree::SellerTransfer.create!(
      currency: 'USD',
      kind: 'earning',
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      amount: 40,
      status: 'processing',
      order: spree_orders(:empty).tap { |order| order.update!(seller: seller) }
    )

    expect { described_class.perform_now(seller.id) }.
      not_to have_enqueued_job(Spree::SellerTransfers::ExecutePendingJob)
  end
end
