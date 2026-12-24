require 'spec_helper'

describe Spree::EmailTemplates::Revert do
  use_record_fixtures

  include_context 'with an editable email template'

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let!(:template) do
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

  before do
    Spree::EmailTemplateRevision.create!(
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      email_template: template
    )
    Spree::EmailTemplateDraft.create!(
      locale: 'any',
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Draft</mj-text></mj-column></mj-section>',
      base_subject: 'Reset {{ store.name }}',
      base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
      store: store,
      key: editable_key
    )
  end

  it 'marks the published version reverted, discards the draft and keeps the history' do
    described_class.new.call(store: store, key: editable_key, actor: admin)

    expect(template.reload).to be_reverted
    expect(template.reverted_by).to eq(admin)
    expect(template.revisions.count).to eq(1)
    expect(store.email_template_drafts.count).to eq(0)
  end

  it 'keeps a draft saved after the one the admin saw' do
    store.email_template_drafts.first.update!(body: 'Newer')

    result = described_class.new.call(store: store, key: editable_key, actor: admin, lock_version: 0)

    expect(result.error.value).to eq(:stale)
    expect(template.reload).to be_published
  end

  it 'refuses when the draft the admin saw was published or discarded since' do
    store.email_template_drafts.destroy_all

    expect(described_class.new.call(store: store, key: editable_key, actor: admin, lock_version: 0).error.value).to eq(:stale)
    expect(template.reload).to be_published
  end
end
