# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::NewsletterSubscribersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  describe 'POST #create' do
    let!(:account) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'member@example.com'
      )
    end

    it 'does not tell a guest whether an account exists for the email' do
      post :create, params: { email: account.email }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['customer_id']).to be_nil
    end

    context 'as a signed-in customer subscribing someone else\'s verified address' do
      let!(:subscriber) { Spree::NewsletterSubscriber.create!(verified_at: Time.current, customer: account, email: account.email, store: store) }

      before { request.headers['Authorization'] = "Bearer #{jwt_token}" }

      it 'does not take over the subscription' do
        post :create, params: { email: account.email }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['customer_id']).to be_nil
        expect(subscriber.reload.customer).to eq(account)

        delete :destroy, params: { id: subscriber.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(Spree::NewsletterSubscriber.exists?(subscriber.id)).to be(true)
      end
    end
  end

  describe 'POST #verify' do
    # `token[k]=x` and `token[]=x` arrive as a Hash and an Array, not a token.
    it 'treats a token sent as a hash as missing' do
      post :verify, params: { token: { a: 'x' } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('parameter_missing')
      expect(json_response['error']['message']).to eq('token is required')
    end
  end

  describe 'DELETE #destroy' do
    # Opt in via update_column — setting accepts_email_marketing through the
    # model auto-subscribes the customer and collides with our subscriber.
    let(:marketing_customer) { spree_customers(:jane) }
    let!(:subscriber) do
      Spree::NewsletterSubscriber.create!(verified_at: Time.current, customer: marketing_customer, email: marketing_customer.email, store: store)
    end

    it 'destroys the subscription and clears the customer opt-in when none remain' do
      marketing_customer.update_column(:accepts_email_marketing, true)
      token = subscriber.generate_token_for(:unsubscribe)

      delete :destroy, params: { id: subscriber.prefixed_id, token: token }

      expect(response).to have_http_status(:no_content)
      expect(Spree::NewsletterSubscriber.exists?(subscriber.id)).to be(false)
      expect(marketing_customer.reload.accepts_email_marketing).to be(false)
    end

    it 'rejects a wrong token' do
      delete :destroy, params: { id: subscriber.prefixed_id, token: 'wrong' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('invalid_token')
      expect(Spree::NewsletterSubscriber.exists?(subscriber.id)).to be(true)
    end

    it 'rejects a token sent as an array' do
      delete :destroy, params: { id: subscriber.prefixed_id, token: ['x'] }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('invalid_token')
      expect(Spree::NewsletterSubscriber.exists?(subscriber.id)).to be(true)
    end
  end

  describe 'POST #request_unsubscribe' do
    context 'when the email matches a subscriber on the current store' do
      let!(:subscriber) { Spree::NewsletterSubscriber.create!(verified_at: Time.current, email: 'reader@example.com', store: store) }

      it 'returns 202 accepted' do
        post :request_unsubscribe, params: { email: subscriber.email }

        expect(response).to have_http_status(:accepted)
      end

      it 'publishes newsletter_subscriber.unsubscribe_requested with the unsubscribe_token' do
        expect_any_instance_of(Spree::NewsletterSubscriber).to receive(:publish_event)
          .with('newsletter_subscriber.unsubscribe_requested', hash_including('unsubscribe_token', 'id', 'email', 'store_id'))

        post :request_unsubscribe, params: { email: subscriber.email }
      end

      context 'with redirect_url' do
        context 'when redirect_url is in the store allowed origins' do
          let!(:allowed_origin) { Spree::AllowedOrigin.create!(store: store, origin: 'https://myshop.com') }

          it 'includes redirect_url in the event payload' do
            expect_any_instance_of(Spree::NewsletterSubscriber).to receive(:publish_event)
              .with('newsletter_subscriber.unsubscribe_requested', hash_including('redirect_url' => 'https://myshop.com/unsubscribe'))

            post :request_unsubscribe, params: { email: subscriber.email, redirect_url: 'https://myshop.com/unsubscribe' }
          end

          it 'silently drops redirect_url when it does not match allowed origins' do
            expect_any_instance_of(Spree::NewsletterSubscriber).to receive(:publish_event)
              .with('newsletter_subscriber.unsubscribe_requested', hash_not_including('redirect_url'))

            post :request_unsubscribe, params: { email: subscriber.email, redirect_url: 'https://evil.com/phish' }

            expect(response).to have_http_status(:accepted)
          end
        end

        context 'when the store has no allowed origins' do
          it 'silently drops redirect_url' do
            expect_any_instance_of(Spree::NewsletterSubscriber).to receive(:publish_event)
              .with('newsletter_subscriber.unsubscribe_requested', hash_not_including('redirect_url'))

            post :request_unsubscribe, params: { email: subscriber.email, redirect_url: 'https://anything.com/unsubscribe' }
          end
        end
      end
    end

    context 'when the email is unknown' do
      it 'returns 202 accepted (anti-enumeration)' do
        expect_any_instance_of(Spree::NewsletterSubscriber).not_to receive(:publish_event)

        post :request_unsubscribe, params: { email: 'nobody@example.com' }

        expect(response).to have_http_status(:accepted)
      end
    end

    context 'when the email belongs to a subscriber on a different store' do
      let(:other_store) { spree_stores(:other) }
      let!(:subscriber) { Spree::NewsletterSubscriber.create!(verified_at: Time.current, email: 'reader@example.com', store: other_store) }

      it 'returns 202 accepted and does not publish an event' do
        expect_any_instance_of(Spree::NewsletterSubscriber).not_to receive(:publish_event)

        post :request_unsubscribe, params: { email: subscriber.email }

        expect(response).to have_http_status(:accepted)
      end
    end

    context 'when email is missing' do
      it 'returns 202 accepted (anti-enumeration)' do
        expect_any_instance_of(Spree::NewsletterSubscriber).not_to receive(:publish_event)

        post :request_unsubscribe, params: {}

        expect(response).to have_http_status(:accepted)
      end
    end
  end
end
