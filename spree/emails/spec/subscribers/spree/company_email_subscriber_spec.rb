require 'spec_helper'

describe Spree::CompanyEmailSubscriber do
  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  def call(name, record)
    described_class.new.call(instance_double(Spree::Event, name: name, payload: { 'id' => record.prefixed_id }))
  end

  # Subscribers reload the store, so the address is stubbed on every instance.
  def stub_notifications_email(address)
    allow_any_instance_of(Spree::Store).to receive(:new_order_notifications_email).and_return(address)
  end

  def handle(invitation)
    call('company_invitation.created', invitation)
  end

  it 'mails the invite when an invitation is created' do
    invitation = Spree::CompanyInvitation.create!(email: 'colleague1@example.com', company: company)

    expect {
      handle(invitation)
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with(
      'Spree::CompanyMailer', 'invitation_email', 'deliver_now', args: [invitation.id]
    )
  end

  it 'stays silent for an invitation that is no longer pending' do
    invitation = Spree::CompanyInvitation.create!(email: 'colleague2@example.com', company: company)
    invitation.revoke!

    expect { handle(invitation) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'stays silent when the store has consumer transactional emails off' do
    invitation = Spree::CompanyInvitation.create!(email: 'colleague3@example.com', company: company)
    store.update!(preferences: store.preferences.merge(send_consumer_transactional_emails: false))

    expect { handle(invitation) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'mails the invite through the registered subscribers', events: true do
    perform_enqueued_jobs do
      expect { Spree::CompanyInvitation.create!(company: company, email: 'buyer@example.com') }.
        to change { ActionMailer::Base.deliveries.count }.by(1)
    end

    expect(ActionMailer::Base.deliveries.last.to).to eq(['buyer@example.com'])
  end

  describe 'company.registered' do
    let(:company) { Spree::Company.create!(name: 'Nowak Tools', store: store, status: 'pending') }

    before { stub_notifications_email('owner@example.com') }

    it 'tells the store about a company waiting for review' do
      expect { call('company.registered', company) }.to have_enqueued_mail(Spree::CompanyMailer, :store_owner_notification_email).with(company.id)
    end

    it 'stays silent for a company approved automatically' do
      company.update!(status: 'active')

      expect { call('company.registered', company) }.not_to have_enqueued_mail(Spree::CompanyMailer)
    end

    it 'stays silent when the store has no address for notifications' do
      stub_notifications_email('')

      expect { call('company.registered', company) }.not_to have_enqueued_mail(Spree::CompanyMailer)
    end

    context 'when the customer who registered it has not confirmed their email' do
      let(:founder) { create_customer(email: 'founder@example.com') }

      before do
        company.update!(registered_by: founder)
        Spree::CompanyMembership.create!(company: company, customer: founder)
      end

      it 'waits for the confirmation, and sends the notice once' do
        expect { call('company.registered', company) }.not_to have_enqueued_mail(Spree::CompanyMailer)

        founder.update!(email_confirmed_at: Time.current)

        expect { 2.times { call('customer.email_confirmed', founder) } }.
          to have_enqueued_mail(Spree::CompanyMailer, :store_owner_notification_email).with(company.id).once
      end

      it 'sends the notice on the retry when the queue refused it' do
        founder.update!(email_confirmed_at: Time.current)
        refused = instance_double(ActionMailer::MessageDelivery, deliver_later: false)
        allow(Spree::CompanyMailer).to receive(:store_owner_notification_email).and_return(refused)
        expect { call('customer.email_confirmed', founder) }.to raise_error(ActiveJob::EnqueueError)
        allow(Spree::CompanyMailer).to receive(:store_owner_notification_email).and_call_original

        expect { call('customer.email_confirmed', founder) }.to have_enqueued_mail(Spree::CompanyMailer, :store_owner_notification_email).once
      end
    end
  end

  describe 'company.approved' do
    let(:founder) { create_customer(email: 'founder@example.com', email_confirmed_at: Time.current) }

    it 'stays silent for a company staff created' do
      expect { call('company.approved', company) }.not_to have_enqueued_mail(Spree::CompanyMailer)
    end

    context 'when the customer who registered it has not confirmed their email' do
      before do
        founder.update!(email_confirmed_at: nil)
        company.update!(registered_by: founder, status: 'active')
        Spree::CompanyMembership.create!(company: company, customer: founder)
        expect { call('company.approved', company) }.not_to have_enqueued_mail(Spree::CompanyMailer)
        founder.update!(email_confirmed_at: Time.current)
      end

      it 'waits for the confirmation, and sends the email once' do
        expect { 2.times { call('customer.email_confirmed', founder) } }.
          to have_enqueued_mail(Spree::CompanyMailer, :approved_email).with(company.id).once
      end

      it 'sends the email on the retry when the queue refused it' do
        refused = instance_double(ActionMailer::MessageDelivery, deliver_later: false)
        allow(Spree::CompanyMailer).to receive(:approved_email).and_return(refused)
        expect { call('customer.email_confirmed', founder) }.to raise_error(ActiveJob::EnqueueError)
        allow(Spree::CompanyMailer).to receive(:approved_email).and_call_original

        expect { call('customer.email_confirmed', founder) }.to have_enqueued_mail(Spree::CompanyMailer, :approved_email).once
      end

      it 'keeps waiting when they changed their address before the email was sent' do
        founder.update!(email: 'new@example.com')
        expect { call('customer.email_confirmed', founder) }.not_to have_enqueued_mail(Spree::CompanyMailer)

        founder.update!(email_confirmed_at: Time.current)
        expect { call('customer.email_confirmed', founder) }.to have_enqueued_mail(Spree::CompanyMailer, :approved_email).once
      end

      it 'sends nothing for a company suspended in the meantime' do
        company.update!(status: 'suspended')

        expect { call('customer.email_confirmed', founder) }.not_to have_enqueued_mail(Spree::CompanyMailer)
      end
    end

    it 'sends nothing on a later confirmation when the email already went out' do
      company.update!(registered_by: founder, status: 'active')
      call('company.approved', company)

      expect { call('customer.email_confirmed', founder) }.not_to have_enqueued_mail(Spree::CompanyMailer)
    end

    it 'mails the store on registration and the customer on approval', events: true do
      stub_store_preferences(company_registration: true)
      stub_notifications_email('owner@example.com')

      perform_enqueued_jobs do
        registered = Spree::Companies::Register.call(store: store, customer: founder, name: 'Nowak Tools').value
        expect(ActionMailer::Base.deliveries.last.to).to eq(['owner@example.com'])

        Spree::Companies::Approve.call(company: registered)
      end

      expect(ActionMailer::Base.deliveries.last.to).to eq(['founder@example.com'])
    end
  end
end
