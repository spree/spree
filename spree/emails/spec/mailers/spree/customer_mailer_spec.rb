require 'spec_helper'
require 'email_spec'

describe Spree::CustomerMailer, type: :mailer do
  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let(:store) { @default_store }
  let(:user) { create_customer(email: 'customer@example.com') }
  let(:reset_token) { 'secret-reset-token' }

  describe '#password_reset_email' do
    it 'sends to the user with the store-prefixed subject' do
      message = described_class.password_reset_email(user, reset_token, store)

      expect(message.to).to eq(['customer@example.com'])
      expect(message.from).to eq([store.mail_from_address])
      expect(message.subject).to eq("#{store.name} #{I18n.t('spree.customer_mailer.password_reset_email.subject')}")
    end

    it 'links to the storefront URL with the reset token appended' do
      message = described_class.password_reset_email(user, reset_token, store)

      expect(message).to have_body_text("token=#{reset_token}")
      expect(message).to have_body_text(store.storefront_url.to_s)
    end

    it 'prefers the redirect URL when one was validated by the API' do
      message = described_class.password_reset_email(user, reset_token, store, redirect_url: 'https://storefront.example.com/account/reset-password')

      expect(message).to have_body_text("https://storefront.example.com/account/reset-password?token=#{reset_token}")
    end
  end

  describe '#email_confirmation_email' do
    it 'never sends the link to an address other than the one it confirms' do
      customer = create_customer(email: 'first@example.com')
      token = customer.generate_token_for(:email_confirmation)
      stale = Spree.customer_class.find(customer.id).tap { |record| record.email = 'second@example.com' }

      expect { described_class.email_confirmation_email(stale, token, store).deliver_now }.
        not_to(change { ActionMailer::Base.deliveries.count })
    end

    let(:token) { user.generate_token_for(:email_confirmation) }

    it 'links to the storefront page that confirms the address' do
      message = described_class.email_confirmation_email(user, token, store)

      expect(message.to).to eq(['customer@example.com'])
      expect(message.subject).to eq("#{store.name} Confirm Your Email Address")
      expect(message).to have_body_text("#{store.storefront_url}/account/confirm-email?token=#{CGI.escape(token)}")
    end

    it 'is not sent once the address was confirmed or changed' do
      token
      user.update!(email: 'new@example.com')

      expect { described_class.email_confirmation_email(user, token, store).deliver_now }.
        not_to(change { ActionMailer::Base.deliveries.count })
    end
  end

  describe '#data_request_confirmation_email' do
    let(:data_request) { Spree::DataRequest.create!(status: 'awaiting_confirmation', kind: 'access', store: store, customer: user) }
    let(:confirmation_token) { 'secret-confirmation-token' }

    it 'sends to the address the request names' do
      message = described_class.data_request_confirmation_email(data_request, confirmation_token)

      expect(message.to).to eq(['customer@example.com'])
      expect(message.subject).to eq(
        "#{store.name} #{I18n.t('spree.customer_mailer.data_request_confirmation_email.access.subject')}"
      )
    end

    it 'links to the storefront URL with the token appended' do
      message = described_class.data_request_confirmation_email(data_request, confirmation_token)

      expect(message).to have_body_text("token=#{confirmation_token}")
      expect(message).to have_body_text(store.storefront_url.to_s)
    end

    it 'prefers the redirect URL the API validated' do
      message = described_class.data_request_confirmation_email(
        data_request, confirmation_token, redirect_url: 'https://storefront.example.com/account/data-requests/confirm'
      )

      expect(message).to have_body_text(
        "https://storefront.example.com/account/data-requests/confirm?token=#{confirmation_token}"
      )
    end

    it 'says plainly that an erasure cannot be undone' do
      data_request.update!(kind: Spree::DataRequest::ERASURE)

      message = described_class.data_request_confirmation_email(data_request, confirmation_token)

      expect(message.subject).to include(I18n.t('spree.customer_mailer.data_request_confirmation_email.erasure.subject'))
      expect(message).to have_body_text('This cannot be undone')
    end
  end

  describe '#data_export_email' do
    let(:data_request) { Spree::DataRequest.create!(kind: 'access', store: store, customer: user) }

    before { Spree::DataRequests::Fulfill.call(data_request: data_request) }

    it 'sends to the person who asked for their data' do
      message = described_class.data_export_email(data_request.reload)

      expect(message.to).to eq(['customer@example.com'])
      expect(message.subject).to eq("#{store.name} #{I18n.t('spree.customer_mailer.data_export_email.subject')}")
    end

    it 'carries a link to the file' do
      message = described_class.data_export_email(data_request.reload)

      expect(message).to have_body_text(I18n.t('spree.customer_mailer.data_export_email.action'))
    end
  end
end
