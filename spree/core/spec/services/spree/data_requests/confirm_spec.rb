require 'spec_helper'

RSpec.describe Spree::DataRequests::Confirm do
  let(:store) { @default_store }
  let(:data_request) do
    customer = Spree.customer_class.create!(store: store, email: 'jane@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe')
    Spree::DataRequest.create!(
      store: store,
      customer: customer,
      email: customer.email,
      kind: Spree::DataRequest::ACCESS,
      status: 'awaiting_confirmation'
    )
  end

  subject(:result) { described_class.call(data_request: data_request) }

  it 'opens the request and queues the work' do
    expect { result }.to have_enqueued_job(Spree::DataRequests::ProcessJob).with(data_request.prefixed_id)
    expect(result).to be_success
    expect(data_request.reload).to be_pending
  end

  it 'changes nothing when the link is followed again' do
    described_class.call(data_request: data_request)

    expect { result }.not_to have_enqueued_job(Spree::DataRequests::ProcessJob)
    expect(result).to be_success
  end

  it 'refuses a request whose account has moved to another address' do
    data_request.customer.update_columns(email: 'someone-else@example.com')

    expect { result }.not_to have_enqueued_job(Spree::DataRequests::ProcessJob)
    expect(result).to be_failure
    expect(data_request.reload).to be_lapsed
  end

  it 'refuses a request left unconfirmed past the window' do
    data_request.update_columns(requested_at: (Spree::DataRequest::CONFIRMATION_WINDOW + 1.minute).ago)

    expect { result }.not_to have_enqueued_job(Spree::DataRequests::ProcessJob)
    expect(result).to be_failure
    expect(data_request.reload).to be_lapsed
  end
end
