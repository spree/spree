# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::CustomerEmailConfirmationSubscriber, events: true do
  let(:store) { @default_store }
  let(:customer) { create_customer(email: 'founder@example.com') }

  before { stub_store_preferences(company_registration: true, require_customer_email_confirmation: true) }

  def register
    perform_enqueued_jobs { Spree::Companies::Register.call(store: store, customer: customer, name: 'Nowak Tools') }
  end

  it 'mails a working link to a customer who registers a company' do
    register

    message = ActionMailer::Base.deliveries.last
    expect(message.to).to eq(['founder@example.com'])
    token = CGI.unescape(message.html_part.decoded[%r{#{Regexp.escape(store.storefront_url)}/account/confirm-email\?token=([^"&]+)}, 1])
    expect(store.customers.find_by_token_for(:email_confirmation, token)).to eq(customer)
  end

  it 'sends nothing for an ordinary signup' do
    perform_enqueued_jobs { expect { customer }.not_to(change { ActionMailer::Base.deliveries.count }) }
  end

  it 'stays silent when the store sends its own customer email' do
    allow_any_instance_of(Spree::Store).to receive(:prefers_send_consumer_transactional_emails?).and_return(false)

    expect { register }.not_to(change { ActionMailer::Base.deliveries.count })
  end
end
