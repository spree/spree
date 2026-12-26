require 'spec_helper'

RSpec.describe Spree::SellerPayouts::SweepDueJob do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind).tap { |seller| seller.update!(status: 'approved') } }

  # Every approved seller is swept, so an example approves the ones it is about.
  before { Spree::Seller.update_all(status: 'pending') }

  def enqueued_seller_ids
    enqueued_jobs.
      select { |job| job[:job] == Spree::SellerPayouts::SweepSellerJob }.
      map { |job| job[:args].first }
  end

  it 'hands an approved seller to a job of their own' do
    seller

    described_class.perform_now

    expect(enqueued_seller_ids).to contain_exactly(seller.id)
  end

  it 'ignores a seller who is not approved' do
    Spree::Seller.create!(name: 'Seller 1', store: store, status: 'pending')

    described_class.perform_now

    expect(enqueued_seller_ids).to be_empty
  end

  # Every marketplace on the installation is swept, each seller reached
  # through the store that owns them.
  it 'reaches sellers across every store' do
    seller
    other_seller = Spree::Seller.create!(
      name: 'Seller 2',
      status: 'approved',
      terms_accepted_at: Time.current,
      store: spree_stores(:other)
    )

    described_class.perform_now

    expect(enqueued_seller_ids).to contain_exactly(seller.id, other_seller.id)
  end

  # Whether a seller is actually due is the per-seller job's question — this
  # one only fans out, so a settled seller still gets a job that decides to do
  # nothing. Asking here would mean running the interval logic twice.
  it 'leaves the due date to the job it enqueues' do
    Spree::SellerPayout.create!(
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      currency: 'USD',
      status: 'completed',
      amount: 40
    )

    described_class.perform_now

    expect(enqueued_seller_ids).to contain_exactly(seller.id)
  end

  # A marketplace with many sellers takes long enough to fan out that a deploy
  # can land mid-run, and re-enqueueing every seller already handed off is
  # work a marketplace pays for twice.
  describe 'resuming after an interruption' do
    let(:other_store) { spree_stores(:other) }
    let!(:other_seller) do
      Spree::Seller.create!(
        name: 'Seller 3',
        status: 'approved',
        terms_accepted_at: Time.current,
        store: other_store
      )
    end

    def run_with_continuation(cursor)
      job = described_class.new
      job.continuation = ActiveJob::Continuation.new(
        job, 'completed' => [], 'current' => ['fan_out', cursor]
      )
      job.perform_now
    end

    it 'skips the stores it already fanned out' do
      seller
      # The cursor is `succ` of the last store handed off, so resuming at the
      # second store's id means the first is done. Stated rather than assumed:
      # nothing here promises an id ordering, and without this the example
      # could pass by reaching both stores for the wrong reason.
      expect(store.id).to be < other_store.id

      run_with_continuation(other_store.id)

      expect(enqueued_seller_ids).to contain_exactly(other_seller.id)
    end

    # `advance!` stores `succ`, so a run interrupted *during* a store leaves a
    # cursor pointing at that same store and it is fanned out again. Cheap,
    # and the alternative — a second cursor over sellers — would cost the
    # (store_id, status) index the per-store lookup depends on.
    it 'replays a store it was interrupted inside' do
      seller
      expect(store.id).to be < other_store.id

      run_with_continuation(store.id)

      expect(enqueued_seller_ids).to contain_exactly(seller.id, other_seller.id)
    end

    it 'reaches every store when starting fresh' do
      seller

      run_with_continuation(nil)

      expect(enqueued_seller_ids).to contain_exactly(seller.id, other_seller.id)
    end
  end
end
