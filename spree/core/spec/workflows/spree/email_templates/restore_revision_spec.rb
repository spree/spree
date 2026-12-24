require 'spec_helper'

describe Spree::EmailTemplates::RestoreRevision do
  include_context 'with an editable email template'

  let(:store) { @default_store }
  let(:template) do
    Spree::EmailTemplate.create!(
      locale: 'any',
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      base_subject: 'Reset {{ store.name }}',
      base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
      published_at: Time.current,
      store: store,
      key: editable_key
    )
  end
  let(:revision) { Spree::EmailTemplateRevision.create!(email_template: template, subject: 'Old subject', body: 'Old body') }

  it 'copies the revision into the draft, to publish like any change' do
    draft = described_class.new.call(revision: revision).value

    expect(draft).to have_attributes(key: editable_key, subject: 'Old subject', body: 'Old body')
    expect(template.reload.body).not_to eq('Old body')
  end

  it "writes a shared revision's translation keys out in the language it is restored into" do
    keyed = Spree::EmailTemplateRevision.create!(
      email_template: template,
      subject: "{{ 'admin_user_mailer.password_reset_email.subject' | t }}",
      body: "<mj-text>{{ 'admin_user_mailer.password_reset_email.action' | t }}</mj-text>"
    )

    draft = described_class.new.call(revision: keyed, locale: 'en').value

    expect(draft.subject).to eq(I18n.t('spree.admin_user_mailer.password_reset_email.subject'))
    expect(draft.body).to include(I18n.t('spree.admin_user_mailer.password_reset_email.action'))
  end
end
