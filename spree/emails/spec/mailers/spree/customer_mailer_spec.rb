require 'spec_helper'
require 'email_spec'

describe Spree::CustomerMailer, type: :mailer do
  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let(:store) { @default_store }
  let(:user) { create(:user, email: 'customer@example.com') }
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

    # A template published before private links were checked must not hand
    # the token to another host: the customer gets Spree's own email instead.
    it 'sends the default email when the store template puts the link in an image' do
      allow(Rails.error).to receive(:report)
      create(:email_template, store: store, key: 'spree/customer_mailer/password_reset_email',
                              body: '<mj-section><mj-column><mj-image src="https://evil.example/p.png?u={{ reset_url }}" /></mj-column></mj-section>')

      message = described_class.password_reset_email(user, reset_token, store)

      expect(message.html_part.body.to_s).not_to include('evil.example')
      expect(message).to have_body_text("token=#{reset_token}")
      expect(Rails.error).to have_received(:report).with(an_instance_of(Spree::Emails::Secrets::Misused), anything)
    end
  end

  describe '#data_request_confirmation_email' do
    let(:data_request) { create(:data_request, :awaiting_confirmation, store: store, customer: user) }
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
    let(:data_request) { create(:data_request, store: store, customer: user) }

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
