require 'spec_helper'

describe Spree::EmailTemplate, type: :model do
  include_context 'with an editable email template'

  let(:store) { @default_store }

  it 'only accepts templates merchants may edit' do
    template = Spree::EmailTemplate.new(
      locale: 'any',
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      base_subject: 'Reset {{ store.name }}',
      base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
      published_at: Time.current,
      store: store,
      key: 'spree/webhook_mailer/endpoint_disabled'
    )

    expect(template).not_to be_valid
    expect(template.errors[:key]).to be_present
  end

  it 'stores the version for every language as "any", never empty' do
    expect(Spree::EmailTemplate.create!(
      key: 'spree/admin_user_mailer/password_reset_email',
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      base_subject: 'Reset {{ store.name }}',
      base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
      published_at: Time.current,
      store: store,
      locale: ''
    ).locale).to eq('any')
  end

  it 'keeps one version per template and language' do
    Spree::EmailTemplate.create!(
      key: 'spree/admin_user_mailer/password_reset_email',
      locale: 'any',
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      base_subject: 'Reset {{ store.name }}',
      base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
      published_at: Time.current,
      store: store
    )

    expect(Spree::EmailTemplate.new(
             key: 'spree/admin_user_mailer/password_reset_email',
             locale: 'any',
             subject: 'Reset {{ store.name }}',
             body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
             base_subject: 'Reset {{ store.name }}',
             base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
             published_at: Time.current,
             store: store
           )).not_to be_valid
    expect(Spree::EmailTemplate.new(
             key: 'spree/admin_user_mailer/password_reset_email',
             subject: 'Reset {{ store.name }}',
             body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
             base_subject: 'Reset {{ store.name }}',
             base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
             published_at: Time.current,
             store: store,
             locale: 'de'
           )).to be_valid
  end

  describe '#default_changed?' do
    let(:template) do
      Spree::EmailTemplate.new(
        store: @default_store,
        key: 'spree/admin_user_mailer/password_reset_email',
        locale: 'any',
        subject: 'Reset {{ store.name }}',
        body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
        published_at: Time.current,
        base_subject: 'S',
        base_body: 'B'
      )
    end

    it 'is true once the default it started from changes' do
      expect(template.default_changed?(Spree::Emails::Template.new(key: 'k', subject: 'S', body: 'B'))).to be(false)
      expect(template.default_changed?(Spree::Emails::Template.new(key: 'k', subject: 'S', body: 'New'))).to be(true)
    end
  end
end
