require 'spec_helper'

RSpec.describe Spree::DataRequests::Create do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }

  subject(:result) { described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS) }

  it 'opens the request' do
    expect(result).to be_success
    expect(result.value).to be_a(Spree::DataRequest)
    expect(result.value).to be_pending
  end

  it 'queues the work rather than doing it inline' do
    expect { result }.to have_enqueued_job(Spree::DataRequests::ProcessJob)
  end

  it 'records who it is about' do
    expect(result.value.email).to eq(customer.email)
    expect(result.value.customer).to eq(customer)
  end

  describe 'a second request while one is in flight' do
    let!(:existing) { described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS).value }

    it 'returns the request already being worked on' do
      expect(result.value).to eq(existing)
    end

    it 'does not queue a second build' do
      expect { result }.not_to have_enqueued_job(Spree::DataRequests::ProcessJob)
    end
  end

  describe 'once the earlier request has finished' do
    before do
      described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS).
        value.update!(status: 'completed', completed_at: Time.current)
    end

    it 'lets the customer ask again' do
      expect(result.value).to be_pending
      expect(Spree::DataRequest.where(customer_id: customer.id).count).to eq(2)
    end
  end

  # The request reaches guest orders placed at the account's address, so
  # nothing happens until the address confirms it.
  describe 'a request the customer raised themselves' do
    subject(:result) do
      described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS,
                           confirm_by_email: true, redirect_url: 'https://shop.example.com/confirm')
    end

    it 'waits for confirmation instead of queueing the work' do
      expect { result }.not_to have_enqueued_job(Spree::DataRequests::ProcessJob)
      expect(result.value).to be_awaiting_confirmation
    end

    it 'asks the address to confirm it' do
      expect_any_instance_of(Spree::DataRequest).to receive(:publish_event).
        with('data_request.confirmation_requested', anything)

      result
    end

    it 'asks again rather than opening a second request while one waits' do
      first = result.value

      expect_any_instance_of(Spree::DataRequest).to receive(:publish_event).
        with('data_request.confirmation_requested', anything)

      again = described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS,
                                   confirm_by_email: true)

      expect(again.value).to eq(first)
    end

    it 'lapses a request left unconfirmed past the window and opens a new one' do
      first = result.value
      first.update_columns(requested_at: (Spree::DataRequest::CONFIRMATION_WINDOW + 1.minute).ago)

      again = described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS,
                                   confirm_by_email: true)

      expect(first.reload).to be_lapsed
      expect(again.value).not_to eq(first)
      expect(again.value).to be_awaiting_confirmation
    end

    # Staff have checked who they are dealing with, so their request proceeds
    # on its own row and does not wait on the customer's unconfirmed one.
    it 'does not hold up a request staff raise while it waits' do
      waiting = result.value

      staff_request = described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS,
                                           requested_by: spree_admin_users(:admin))

      expect(staff_request.value).not_to eq(waiting)
      expect(staff_request.value).to be_pending
      expect(waiting.reload).to be_lapsed
    end

    it 'emails the current address once the account has moved to another' do
      waiting = result.value
      customer.update_columns(email: 'corrected@example.com')

      again = described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS,
                                   confirm_by_email: true)

      expect(waiting.reload).to be_lapsed
      expect(again.value.email).to eq('corrected@example.com')
    end
  end

  describe 'a customer whose data has already been erased' do
    before { Spree::Customers::Anonymize.call(customer: customer, store: store) }

    it 'refuses the request rather than exporting the tombstone' do
      expect(result).to be_failure
    end

    it 'queues nothing' do
      expect { result }.not_to have_enqueued_job(Spree::DataRequests::ProcessJob)
    end
  end

  # Real threads on a real connection each: the check-then-create window is
  # invisible to sequential calls, because the second one returns from the
  # in-flight check before the race can happen. SQLite serializes writes, so
  # this proves the lock is taken rather than proving it is needed.
  it 'opens one request when two callers race', :db_threads do
    barrier = Concurrent::CyclicBarrier.new(2)

    threads = Array.new(2) do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          barrier.wait
          described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS)
        end
      end
    end
    threads.each(&:join)

    requests = Spree::DataRequest.where(customer_id: customer.id, kind: Spree::DataRequest::ACCESS)

    expect(requests.count).to eq(1)
  end

  it 'treats access and erasure as different requests' do
    described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ACCESS)

    erasure = described_class.call(store: store, customer: customer, kind: Spree::DataRequest::ERASURE)

    expect(erasure.value).to be_erasure
  end

  # A staff export opens its own row and answers it inline. That row is not the
  # customer's request, so it must not stand in for one: handing it back would
  # close their request with a file they can never download.
  it 'does not hand back a request a staff member opened' do
    staff_row = Spree::DataRequest.create!(
      store: store, customer: customer, kind: Spree::DataRequest::ACCESS,
      email: customer.email, requested_by: spree_admin_users(:admin)
    )

    result = described_class.call(store: store, customer: customer,
                                  kind: Spree::DataRequest::ACCESS, process: false)

    expect(result.value).not_to eq(staff_row)
    expect(result.value.requested_by).to be_nil
  end
end
