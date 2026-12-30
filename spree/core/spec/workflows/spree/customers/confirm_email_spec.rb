require 'spec_helper'

RSpec.describe Spree::Customers::ConfirmEmail do
  use_record_fixtures

  let(:customer) { create_customer(email: 'buyer@example.com') }

  def confirm(email = 'buyer@example.com')
    described_class.call(customer: customer, email: email)
  end

  it 'records when the email was confirmed' do
    freeze_time do
      expect(confirm('Buyer@Example.com')).to be_success
      expect(customer.reload.email_confirmed_at).to eq(Time.current)
    end
  end

  it 'publishes customer.email_confirmed the first time only' do
    allow(customer).to receive(:publish_event)

    2.times { confirm }

    expect(customer).to have_received(:publish_event).with('customer.email_confirmed').once
  end

  it 'refuses proof about an address the customer no longer has' do
    customer.update!(email: 'new@example.com')

    expect(confirm).to be_failure
    expect(customer.reload).not_to be_email_confirmed
  end

  # Another request changed the address after the token was looked up.
  it 'reads the address again under the lock' do
    customer
    Spree.customer_class.find(customer.id).update!(email: 'new@example.com')

    expect(confirm).to be_failure
    expect(customer.reload).not_to be_email_confirmed
  end
end
