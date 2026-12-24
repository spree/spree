require 'spec_helper'

# Reset and confirmation tokens are mail arguments, so a queued email must not
# print them in the job log.
RSpec.describe Spree::CustomerMailer, type: :mailer do
  let(:store) { @default_store }
  let(:user) do
    Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      email: 'customer@example.com'
    )
  end
  let(:token) { 'live-credential-value' }
  let(:log) { StringIO.new }

  before do
    allow(ActiveJob::Base).to receive(:logger).and_return(ActiveSupport::Logger.new(log).tap { |l| l.level = :debug })
  end

  it 'queues a password reset without printing the token in the job log' do
    perform_enqueued_jobs { described_class.password_reset_email(user, token, store).deliver_later }

    expect(log.string).to include('Performed Spree::CredentialMailDeliveryJob')
    expect(log.string).not_to include(token)
    expect(email_body(ActionMailer::Base.deliveries.last)).to include(token)
  end

  it 'queues a data request confirmation without printing the token in the job log' do
    data_request = Spree::DataRequest.create!(
      status: 'awaiting_confirmation',
      kind: 'access',
      store: store,
      customer: user
    )

    perform_enqueued_jobs { described_class.data_request_confirmation_email(data_request, token).deliver_later }

    expect(log.string).to include('Performed Spree::CredentialMailDeliveryJob')
    expect(log.string).not_to include(token)
  end
end
