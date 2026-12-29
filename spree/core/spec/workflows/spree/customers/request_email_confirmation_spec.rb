require 'spec_helper'

RSpec.describe Spree::Customers::RequestEmailConfirmation do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { create_customer(email: 'buyer@example.com') }

  before { allow(customer).to receive(:publish_event) }

  def request
    described_class.call(customer: customer, store: store)
  end

  def register_company
    company = Spree::Company.create!(name: 'Acme Corp 1', store: store, registered_by: customer)
    Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)
  end

  it 'asks for the email when a company they registered waits for it' do
    register_company
    request

    expect(customer).to have_received(:publish_event).with('customer.email_confirmation_requested', anything)
  end

  it 'asks for nothing for an ordinary customer' do
    expect(request).to be_success
    expect(customer).not_to have_received(:publish_event)
  end

  it 'asks for nothing once the email is confirmed' do
    register_company
    customer.update!(email_confirmed_at: Time.current)
    request

    expect(customer).not_to have_received(:publish_event)
  end

  it 'asks for nothing when the store does not require it' do
    register_company
    stub_store_preferences(require_company_email_confirmation: false)
    request

    expect(customer).not_to have_received(:publish_event)
  end
end
