require 'spec_helper'

describe Spree::NewsletterMailer, type: :mailer do
  let(:store) { @default_store }
  let(:subscriber) { Spree::NewsletterSubscriber.create!(email: 'guest@example.com', store: store) }

  describe '#email_confirmation' do
    context 'for a subscriber of a non-default store' do
      let(:other_store) do
        Spree::Store.create!(
          code: 'other-1',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          name: 'Second Store',
          mail_from_address: 'hello@second.example.com',
          url: 'second.example.com'
        )
      end
      let(:subscriber) { Spree::NewsletterSubscriber.create!(email: 'guest@example.com', store: other_store) }

      # Regression: the shared header/footer and from address read
      # current_store, which used to fall back to the default store when
      # delivering from a background job.
      it 'brands the email with the subscriber store, not the default store' do
        message = described_class.email_confirmation(subscriber)

        expect(message.from).to eq(['hello@second.example.com'])
        expect(email_body(message)).to include('Second Store')
      end
    end

    context 'when a redirect_url is provided' do
      it 'builds the confirmation link from the redirect URL with the verification token appended' do
        message = described_class.email_confirmation(subscriber, redirect_url: 'https://storefront.example.com/newsletter/confirm')

        expect(email_body(message)).to include("https://storefront.example.com/newsletter/confirm?token=#{subscriber.verification_token}")
      end

      it 'merges the token into an existing query string instead of appending a new one' do
        message = described_class.email_confirmation(subscriber, redirect_url: 'https://storefront.example.com/newsletter/confirm?source=footer')

        expect(email_body(message)).to include("https://storefront.example.com/newsletter/confirm?source=footer&amp;token=#{subscriber.verification_token}")
      end

      it 'preserves a URL fragment when appending the token' do
        message = described_class.email_confirmation(
          subscriber,
          redirect_url: 'https://storefront.example.com/account#newsletter'
        )

        # The token belongs in the query string, not after the fragment.
        expect(email_body(message)).to include(
          "https://storefront.example.com/account?token=#{subscriber.verification_token}#newsletter"
        )
      end
    end

    context 'when no redirect_url is provided' do
      it 'falls back to the store storefront URL' do
        message = described_class.email_confirmation(subscriber)

        expect(email_body(message)).to include(store.storefront_url.to_s)
        expect(email_body(message)).to include("token=#{subscriber.verification_token}")
      end
    end

    it 'sends the email to the subscriber' do
      message = described_class.email_confirmation(subscriber)

      expect(message.to).to eq([subscriber.email])
    end
  end
end
