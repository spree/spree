require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::EmailTemplates::RestorationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'
  include_context 'with an editable email template'

  let(:id) { editable_key.tr('/', '.') }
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

  before { request.headers.merge!(headers) }

  it 'copies the revision into the draft' do
    post :create, params: { email_template_id: id, revision_id: revision.prefixed_id }, as: :json

    expect(response).to have_http_status(:created)
    expect(json_response['draft']).to include('subject' => 'Old subject', 'body' => 'Old body')
  end

  it "restores a revision of the version for every language into one language's draft" do
    post :create, params: { email_template_id: id, revision_id: revision.prefixed_id, language: 'de' }, as: :json

    expect(response).to have_http_status(:created)
    expect(store.email_template_drafts.find_by(locale: 'de').body).to eq('Old body')
  end

  it "does not restore another store's revision" do
    other = Spree::EmailTemplateRevision.create!(
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      email_template: Spree::EmailTemplate.create!(locale: 'any', subject: 'Reset {{ store.name }}',
                                                   body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
                                                   base_subject: 'Reset {{ store.name }}',
                                                   base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
                                                   published_at: Time.current, store: spree_stores(:other), key: editable_key)
    )

    post :create, params: { email_template_id: id, revision_id: other.prefixed_id }, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
