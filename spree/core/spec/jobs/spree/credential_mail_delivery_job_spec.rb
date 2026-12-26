require 'spec_helper'

RSpec.describe Spree::CredentialMailDeliveryJob do
  use_record_fixtures

  let(:store) { @default_store }
  let(:token) { 'live-reset-token-value' }
  let(:log) { StringIO.new }

  before do
    allow(ActiveJob::Base).to receive(:logger).and_return(ActiveSupport::Logger.new(log).tap { |l| l.level = :debug })
  end

  [Spree::AdminUserMailer, Spree::SellerUserMailer].each do |mailer|
    it "delivers #{mailer.name} password resets without printing the token in the job log" do
      perform_enqueued_jobs do
        mailer.password_reset_email(spree_admin_users(:admin), token, store).deliver_later
      end

      expect(log.string).to include('Performed Spree::CredentialMailDeliveryJob')
      expect(log.string).not_to include(token)
      expect(email_body(ActionMailer::Base.deliveries.last)).to include(token)
    end
  end
end
