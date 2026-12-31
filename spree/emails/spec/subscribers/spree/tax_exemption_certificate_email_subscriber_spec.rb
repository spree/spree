require 'spec_helper'

describe Spree::TaxExemptionCertificateEmailSubscriber do
  use_record_fixtures

  let(:sender) { create_customer(email: 'buyer@example.com', email_confirmed_at: Time.current) }
  let(:company) { Spree::Company.create!(name: 'Acme', store: @default_store) }
  let(:certificate) do
    company.tax_exemption_certificates.create!(
      certificate_number: 'TX-1', submitted_by_customer: true, submitted_by: sender,
      tax_exemption_reason: @default_store.tax_exemption_reasons.find_or_create_by!(code: 'RESALE') { |reason| reason.name = 'Resale' }
    )
  end
  let!(:membership) { company.memberships.create!(customer: sender, role: company.admin_role) }
  let(:deliveries) { ActionMailer::Base.deliveries }

  before do
    allow_any_instance_of(Spree::Store).to receive(:new_order_notifications_email).and_return('owner@example.com')
    certificate
    deliveries.clear
  end

  def publish(action)
    perform_enqueued_jobs do
      event = instance_double(Spree::Event, name: "tax_exemption_certificate.#{action}", payload: { 'id' => certificate.prefixed_id })
      described_class.new.call(event)
    end
  end

  it 'tells staff, with a link to the company' do
    publish('submitted')

    expect(deliveries.sole.to).to eq(['owner@example.com'])
    expect(deliveries.sole.html_part.decoded).to include('Acme', 'TX-1', "/companies/#{company.prefixed_id}")
  end

  it 'waits with staff\'s email for a registrant who has not confirmed their address' do
    allow_any_instance_of(Spree::Company).to receive(:awaiting_email_confirmation?).and_return(true)

    publish('submitted')

    expect(deliveries).to be_empty
  end

  it 'tells staff once that registrant confirms, when the company is already approved' do
    company.update_columns(registered_by_id: sender.id, status: 'active')
    confirm = lambda {
      perform_enqueued_jobs do
        described_class.new.call(instance_double(Spree::Event, name: 'customer.email_confirmed', payload: { 'id' => sender.prefixed_id }))
      end
    }

    confirm.call
    expect(deliveries.sole.to).to eq(['owner@example.com'])

    deliveries.clear
    company.update_columns(status: 'pending')
    confirm.call
    expect(deliveries).to be_empty
  end

  it 'tells whoever sent it about the decision' do
    certificate.update!(status: 'verified')
    publish('verified')
    certificate.update!(status: 'revoked')
    publish('revoked')

    expect(deliveries.map(&:to)).to eq([['buyer@example.com'], ['buyer@example.com']])
    expect(deliveries.map(&:subject).uniq.size).to eq(2)
  end

  it 'tells nobody who has left the company, and nothing about one staff added' do
    certificate.update!(status: 'verified')
    membership.destroy!
    publish('verified')
    certificate.update!(submitted_by: nil)
    publish('verified')

    expect(deliveries).to be_empty
  end
end
