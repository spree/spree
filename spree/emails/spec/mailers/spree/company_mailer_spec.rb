require 'spec_helper'
require 'email_spec'

describe Spree::CompanyMailer, type: :mailer do
  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial') }
  let(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@example.com') }

  describe '#invitation_email' do
    it 'sends to the invited email with the store-prefixed subject' do
      message = described_class.invitation_email(invitation)

      expect(message.to).to eq(['new@example.com'])
      expect(message.from).to eq([store.mail_from_address])
      expect(message.subject).to include(store.name)
      expect(message.subject).to include('Acme Industrial')
    end

    # The queue can sit for minutes; an invitation revoked in that window must
    # not still arrive carrying a working token.
    it 'sends nothing when the invitation stopped being pending after enqueue' do
      invitation.revoke!

      expect {
        described_class.invitation_email(invitation.id).deliver_now
      }.not_to change { ActionMailer::Base.deliveries.count }
    end

    it 'links to the storefront acceptance page with the token appended' do
      message = described_class.invitation_email(invitation)

      expect(message).to have_body_text("token=#{invitation.token}")
      expect(message).to have_body_text('company-invitation')
    end
  end

  describe '#store_owner_notification_email' do
    let(:founder) { create_customer(email: 'founder@example.com', first_name: 'Ada', last_name: 'Nowak') }
    let(:company) do
      Spree::Company.create!(
        store: store,
        name: 'Nowak Tools',
        status: 'pending',
        registered_by: founder,
        metadata: { registration: { vat_number: 'PL123', website: '<a href="https://evil.test">site</a>', fax: nil } }
      )
    end

    before { allow(store).to receive(:new_order_notifications_email).and_return('owner@example.com') }

    it 'tells the store who registered the company, with a link to review it' do
      message = described_class.store_owner_notification_email(company)

      expect(message.to).to eq(['owner@example.com'])
      expect(message.subject).to include('Nowak Tools')
      expect(message).to have_body_text('Ada Nowak')
      expect(message).to have_body_text('founder@example.com')
      expect(message).to have_body_text("/#{store.prefixed_id}/companies/#{company.prefixed_id}")
    end

    it 'prints the answers as text, never as a link' do
      html = described_class.store_owner_notification_email(company).html_part.decoded

      expect(html).to include('vat_number: PL123', 'website: &lt;a href=&quot;https://evil.test&quot;&gt;')
      expect(html).not_to include('<a href="https://evil.test"')
    end

    it 'prints the custom fields the customer filled in' do
      industry = create_custom_field_definition(
        resource_type: 'Spree::Company',
        store: store,
        key: 'industry',
        label: 'Industry',
        storefront_writable: true
      )
      company.set_custom_field(industry, 'Construction')

      expect(described_class.store_owner_notification_email(company).html_part.decoded).to include('Industry: Construction')
    end

    it 'renders without a founder or readable answers' do
      company.update!(registered_by: nil, metadata: { registration: 'edited by staff' })

      html = described_class.store_owner_notification_email(company).html_part.decoded

      expect(html).to include('Nowak Tools')
      expect(html).not_to include('Registered by', 'Registration answers')
    end

    it 'sends nothing once staff have decided' do
      company.update!(status: 'active')

      expect { described_class.store_owner_notification_email(company).deliver_now }.
        not_to change { ActionMailer::Base.deliveries.count }
    end
  end

  describe '#approved_email' do
    let(:founder) { create_customer(email: 'founder@example.com', email_confirmed_at: Time.current) }
    let(:company) do
      Spree::Company.create!(store: store, name: 'Nowak Tools', registered_by: founder).tap do |company|
        company.memberships.create!(customer: founder, role: company.admin_role)
      end
    end

    it 'tells the customer who registered the company, with a link to the storefront' do
      message = described_class.approved_email(company)

      expect(message.to).to eq(['founder@example.com'])
      expect(message.subject).to include('Nowak Tools', store.name)
      expect(message).to have_body_text(store.storefront_url)
    end

    it 'waits when the registrant changed their email before the job ran' do
      founder.update!(email: 'new@example.com')

      expect { described_class.approved_email(company).deliver_now }.not_to change { ActionMailer::Base.deliveries.count }
      expect(company.reload.approval_email_postponed_at).to be_present
    end

    it 'goes out when they confirm just as it was about to wait' do
      founder.update!(email: 'new@example.com')
      allow(company).to receive(:awaiting_email_confirmation?).and_wrap_original do |original|
        original.call.tap { Spree.customer_class.find(founder.id).update!(email_confirmed_at: Time.current) }
      end

      expect { described_class.approved_email(company).deliver_now }.to change { ActionMailer::Base.deliveries.count }.by(1)
      expect(company.reload.approval_email_postponed_at).to be_nil
    end

    it 'sends nothing when the company was suspended before the job ran' do
      company.update!(status: 'suspended')

      expect { described_class.approved_email(company).deliver_now }.not_to change { ActionMailer::Base.deliveries.count }
    end

    it 'sends nothing while a company above it cannot trade' do
      parent = Spree::Company.create!(store: store, name: 'Holding', status: 'suspended')
      company.update!(parent: parent)

      expect { described_class.approved_email(company).deliver_now }.not_to change { ActionMailer::Base.deliveries.count }
    end

    it 'sends nothing to a customer who no longer belongs to the company' do
      company.memberships.sole.destroy!

      expect { described_class.approved_email(company).deliver_now }.not_to change { ActionMailer::Base.deliveries.count }
    end

    it 'sends nothing when the customer was erased before the job ran' do
      company.update!(registered_by: nil)

      expect { described_class.approved_email(company).deliver_now }.not_to change { ActionMailer::Base.deliveries.count }
    end
  end
end
