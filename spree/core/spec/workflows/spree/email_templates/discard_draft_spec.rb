require 'spec_helper'

describe Spree::EmailTemplates::DiscardDraft do
  include_context 'with an editable email template'

  let(:store) { @default_store }
  let!(:draft) do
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

  it 'throws the draft away' do
    described_class.new.call(store: store, key: editable_key, lock_version: 0)

    expect(store.email_template_drafts.count).to eq(0)
  end

  it 'keeps a draft saved after the one the admin saw' do
    draft.update!(body: 'Newer')

    expect(described_class.new.call(store: store, key: editable_key, lock_version: 0).error.value).to eq(:stale)
    expect(store.email_template_drafts.count).to eq(1)
  end
end
