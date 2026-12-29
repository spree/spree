require 'spec_helper'
require Spree::Emails::Engine.root.join('lib/spree/emails/previews/company_preview')

describe Spree::CompanyPreview do
  def register(name, member: true)
    founder = create_customer(email: "#{name}@example.com", email_confirmed_at: Time.current)
    company = Spree::Company.create!(store: @default_store, name: name, registered_by: founder)
    company.memberships.create!(customer: founder, role: company.admin_role) if member
  end

  it 'previews the newest company the approval email can be sent for' do
    register('current')
    register('left', member: false)

    expect(described_class.new.approved_email.to).to eq(['current@example.com'])
  end

  it 'renders in a regional language the toolbar chose, keeping the store name' do
    register('current')

    subject = described_class.new(locale: 'ZH-CN').approved_email.subject

    expect(subject).to eq(I18n.t('spree.company_mailer.approved_email.subject', locale: 'zh-CN', company: 'current', store: @default_store.name))
  end
end
