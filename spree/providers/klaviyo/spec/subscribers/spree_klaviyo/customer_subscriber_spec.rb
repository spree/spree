require 'spec_helper'

RSpec.describe SpreeKlaviyo::CustomerSubscriber do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { spree_customers(:jane) }

  it 'listens under the event prefix customers publish with' do
    prefix = Spree.customer_class.event_prefix

    expect(described_class.subscription_patterns).to contain_exactly("#{prefix}.created", "#{prefix}.updated")
  end

  def handle(name, store: self.store)
    described_class.new.call(spree_event(name, { id: customer.prefixed_id }, store: store))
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

  context 'with an active Klaviyo integration' do
    let!(:integration) { active_integration(store) }

    %w[user.created user.updated].each do |name|
      it "syncs the profile on #{name}" do
        expect { handle(name) }.to have_enqueued_job(SpreeKlaviyo::SyncProfileJob).with(integration, customer)
      end
    end

    it "syncs to the customer's own store whatever store the event names" do
      expect { handle('user.updated', store: spree_stores(:other)) }.to have_enqueued_job(SpreeKlaviyo::SyncProfileJob).with(integration, customer)
    end

    it "leaves another store's Klaviyo account alone" do
      other_store = spree_stores(:other)
      active_integration(other_store)

      expect { handle('user.updated', store: other_store) }.
        to have_enqueued_job(SpreeKlaviyo::SyncProfileJob).with(integration, customer).exactly(:once)
    end
  end

  it 'enqueues nothing without a Klaviyo integration' do
    expect { handle('user.created') }.not_to enqueue_a_klaviyo_job
  end

  it 'enqueues nothing for an inactive integration' do
    Spree::Integrations::Klaviyo.create!(
      preferred_klaviyo_private_api_key: 'pk_test_key',
      preferred_default_newsletter_list_id: 'LIST01',
      store: store,
      active: false
    )

    expect { handle('user.created') }.not_to enqueue_a_klaviyo_job
  end
end
