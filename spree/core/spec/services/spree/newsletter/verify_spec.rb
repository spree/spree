require 'spec_helper'

module Spree
  describe Newsletter::Verify do
    subject(:service) { described_class.new(**params).call }

    let(:params) do
      {
        subscriber: subscriber
      }
    end

    let(:subscriber) { Spree::NewsletterSubscriber.create!(email: 'subscriber@example.com', store: @default_store, customer: user) }

    around do |example|
      travel_to('2137-01-01') { example.run }
    end

    context 'with associated user' do
      let(:user) do
        Spree.customer_class.create!(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'Jane',
          last_name: 'Doe',
          accepts_email_marketing: false
        )
      end

      # Confirming a sign-up is a different gesture from editing a profile,
      # and the stronger evidence of the two — a double opt-in proves the
      # address reaches them.
      it 'records the opt-in as a newsletter confirmation' do
        service

        expect(user.reload.email_marketing_consent_source).
          to eq(Spree::ConsentRecord::NEWSLETTER)
      end

      it 'verifies a subscription' do
        expect { service }.to change { subscriber.reload.verified_at }.from(nil).to('2137-01-01'.to_datetime).
          and change { subscriber.reload.verification_token }.to(nil)
      end

      it 'updates user email marketing attribute' do
        expect { service }.to change { subscriber.customer.accepts_email_marketing }.to(true)
      end
    end

    context 'without user' do
      let(:user) { nil }

      it 'verifies a subscription' do
        expect { service }.to change { subscriber.reload.verified_at }.from(nil).to('2137-01-01'.to_datetime).
          and change { subscriber.reload.verification_token }.to(nil)
      end
    end

    describe 'custom events', events: true do
      let(:user) { nil }

      it 'publishes newsletter_subscriber.verified event when verified' do
        expect(subscriber).to receive(:publish_event).with('newsletter_subscriber.verified')
        allow(subscriber).to receive(:publish_event).with(anything)

        service
      end
    end
  end
end
