# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::SellerMailer do
  let(:store) do
    Spree::Store.create!(
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      name: 'Sparks Marketplace'
    )
  end
  let(:seller) { Spree::Seller.create!(store: store, name: 'Sparks Audio', contact_email: 'seller@example.com') }

  describe '#approved_email' do
    subject(:message) { described_class.approved_email(seller.id) }

    it 'tells the seller they can trade' do
      expect(message.subject).to include('Sparks Marketplace')
      expect(message.to).to eq(['seller@example.com'])
      expect(email_body(message)).to include('Sparks Audio')
    end

    it 'falls back to the dashboard when no seller panel is configured' do
      allow(Spree::Config).to receive(:[]).and_call_original
      allow(Spree::Config).to receive(:[]).with(:seller_panel_url).and_return(nil)
      allow(Spree::Sellers::PanelUrl).to receive(:mounted_panel_url).and_return(nil)

      expect(email_body(message)).to include(%(href="#{Spree::Stores::DashboardUrl.call(store: store)}"))
    end

    context 'when a seller panel URL is configured' do
      before { Spree::Config[:seller_panel_url] = 'https://sellers.example.com' }
      after { Spree::Config[:seller_panel_url] = nil }

      it 'links the dashboard button to the seller panel, not the staff dashboard' do
        expect(email_body(message)).to include('href="https://sellers.example.com"')
      end
    end
  end

  describe '#suspended_email' do
    subject(:message) { described_class.suspended_email(seller.id) }

    it 'tells the seller selling has stopped, and how to reach the operator' do
      expect(message.to).to eq(['seller@example.com'])
      expect(email_body(message)).to include(store.mail_from_address)
    end

    # The operator's note is an internal record — a suspended seller is asked to
    # get in touch rather than handed the verdict verbatim.
    it 'does not leak the operator note' do
      seller.update!(metadata: { 'suspension_reason' => 'Counterfeit goods' })

      expect(email_body(message)).not_to include('Counterfeit goods')
    end
  end

  describe '#rejected_email' do
    subject(:message) { described_class.rejected_email(seller.id) }

    it 'tells the applicant they were not admitted' do
      expect(message.to).to eq(['seller@example.com'])
      expect(email_body(message)).to include('Sparks Audio')
    end

    it 'does not leak the operator note' do
      seller.update!(metadata: { 'rejection_reason' => 'Incomplete paperwork' })

      expect(email_body(message)).not_to include('Incomplete paperwork')
    end
  end

  # The subject is translated inside the store-locale block, not before it.
  # Resolved outside, it would render in whatever locale the delivery job
  # happens to run under — an English subject over a German email.
  describe 'locale' do
    before do
      I18n.backend.store_translations(
        :de,
        spree: { seller_mailer: { approved_email: { subject: 'DE-SUBJECT', heading: 'DE-HEADING' } } }
      )
      store.default_market.update!(default_locale: 'de', supported_locales: 'en,de')
    end

    it 'renders the subject in the store locale, not the job locale' do
      message = I18n.with_locale(:en) { described_class.approved_email(seller.id) }

      expect(message.subject).to include('DE-SUBJECT')
    end
  end

  describe 'recipients' do
    it 'reaches the whole team plus the contact address' do
      member = Spree.admin_user_class.create!(
        password: 'secret123',
        first_name: 'Ada',
        last_name: 'Admin',
        email: 'owner@example.com'
      ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
      seller.add_user(member)

      expect(described_class.approved_email(seller.id).to).
        to match_array(['owner@example.com', 'seller@example.com'])
    end

    it 'does not send at all when there is nobody to tell' do
      seller.update!(contact_email: nil)

      expect(described_class.approved_email(seller.id).to).to be_blank
    end
  end
end
