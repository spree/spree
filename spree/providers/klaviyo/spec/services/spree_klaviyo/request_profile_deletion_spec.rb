require 'spec_helper'

RSpec.describe SpreeKlaviyo::RequestProfileDeletion do
  use_record_fixtures

  let(:store) { @default_store }
  let(:other_store) { spree_stores(:other) }
  let(:customer) do
    Spree.customer_class.create!(
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      store: store,
      email: 'ada@example.com'
    )
  end
  let!(:integration) { active_integration(store) }
  let!(:other_integration) { active_integration(other_store) }

  before do
    Spree::Integrations::Klaviyo.create!(
      preferred_klaviyo_private_api_key: 'pk_test_key',
      preferred_default_newsletter_list_id: 'LIST01',
      store: Spree::Store.create!(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com', mail_from_address: 'no-reply@example.com',
                                  default_currency: 'USD', supported_currencies: 'USD,EUR,GBP'),
      active: false
    )
  end

  # Activation calls Klaviyo, so an active integration is saved as inactive
  # and switched on without the connection check.
  def active_integration(store)
    Spree::Integrations::Klaviyo.create!(
      preferred_klaviyo_private_api_key: 'pk_test_key',
      preferred_default_newsletter_list_id: 'LIST01',
      store: store
    ).tap { |record| record.update_column(:active, true) }
  end

  it 'is registered on the erasure hook' do
    expect(Spree.hooks.for('customers.anonymize.after_anonymize').map(&:class)).to include(described_class)
  end

  it "requests the deletion through the customer's store's integration, 30 minutes later, with the original email" do
    freeze_time do
      expect { Spree::Customers::Anonymize.call(customer: customer, store: store) }.
        to have_enqueued_job(SpreeKlaviyo::DeleteProfileJob).with(integration, 'ada@example.com').at(30.minutes.from_now)
    end

    expect(enqueued_jobs.count { |job| job['job_class'] == 'SpreeKlaviyo::DeleteProfileJob' }).to eq(1)
  end

  # The same email in another store is that store's own customer.
  it "leaves another store's Klaviyo account alone" do
    Spree::Customers::Anonymize.call(customer: customer, store: store)

    other_store_jobs = enqueued_jobs.select do |job|
      job['job_class'].start_with?('SpreeKlaviyo::') &&
        job['arguments'].first.is_a?(Hash) && job['arguments'].first['_aj_globalid'].to_s.end_with?("/#{other_integration.id}")
    end
    expect(other_store_jobs).to be_empty
  end

  it 'sends nothing when erasing someone already erased' do
    Spree::Customers::Anonymize.call(customer: customer, store: store)
    clear_enqueued_jobs

    Spree::Customers::Anonymize.call(customer: customer.reload, store: store)

    expect(enqueued_jobs.pluck('job_class')).not_to include('SpreeKlaviyo::DeleteProfileJob')
  end

  it "unsubscribes the person at once through the customer's store's integration" do
    expect { Spree::Customers::Anonymize.call(customer: customer, store: store) }.
      to have_enqueued_job(SpreeKlaviyo::UpdateSubscriptionJob).with(integration, 'ada@example.com', subscribed: false)

    unsubscribes = enqueued_jobs.select { |job| job['job_class'] == 'SpreeKlaviyo::UpdateSubscriptionJob' }
    expect(unsubscribes.pluck('scheduled_at')).to all(be_nil)
  end

  it "enqueues the erasure's own unsubscribes at once", :events do
    Spree::NewsletterSubscriber.create!(store: store, email: 'ada@example.com', customer: customer)
    Spree::Current.store = store

    perform_enqueued_jobs(only: Spree::Events::SubscriberJob) do
      Spree::Customers::Anonymize.call(customer: customer, store: store)
    end

    unsubscribe = enqueued_jobs.find { |job| job['job_class'] == 'SpreeKlaviyo::UpdateSubscriptionJob' }
    expect(unsubscribe).to be_present
    expect(unsubscribe['scheduled_at']).to be_nil
    expect(unsubscribe['arguments'].second).to eq('ada@example.com')
  end
end
