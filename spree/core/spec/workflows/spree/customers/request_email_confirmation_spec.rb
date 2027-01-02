require 'spec_helper'

RSpec.describe Spree::Customers::RequestEmailConfirmation do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { create_customer(email: 'buyer@example.com') }

  before do
    stub_store_preferences(require_customer_email_confirmation: true, customer_email_confirmation_required_since: 1.day.ago.iso8601(6))
    allow(customer).to receive(:publish_event)
  end

  def request
    described_class.call(customer: customer, store: store)
  end

  def register_company
    company = Spree::Company.create!(name: 'Acme Corp 1', store: store, registered_by: customer)
    Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)
  end

  it 'asks for the email when the customer needs it to sign in' do
    request

    expect(customer).to have_received(:publish_event).with('customer.email_confirmation_requested', anything)
  end

  it 'asks an earlier customer once a company they registered waits for it' do
    customer.update!(created_at: 2.days.ago)
    register_company
    request

    expect(customer).to have_received(:publish_event).with('customer.email_confirmation_requested', anything)
  end

  it 'asks for nothing for a customer from before the store required it' do
    customer.update!(created_at: 2.days.ago)

    expect(request).to be_success
    expect(customer).not_to have_received(:publish_event)
  end

  it 'asks for nothing once the email is confirmed' do
    register_company
    customer.update!(email_confirmed_at: Time.current)
    request

    expect(customer).not_to have_received(:publish_event)
  end

  context 'when the store does not require it to sign in' do
    before { stub_store_preferences(require_customer_email_confirmation: false) }

    it 'asks for nothing' do
      request

      expect(customer).not_to have_received(:publish_event)
    end

    it 'still asks a customer who registered a company' do
      register_company
      request

      expect(customer).to have_received(:publish_event).with('customer.email_confirmation_requested', anything)
    end
  end
end
