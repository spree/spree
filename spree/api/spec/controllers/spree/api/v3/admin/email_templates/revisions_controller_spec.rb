require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::EmailTemplates::RevisionsController, type: :controller do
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

  before { request.headers.merge!(headers) }

  it "lists the template's published versions in one language, newest first" do
    older = Spree::EmailTemplateRevision.create!(
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      email_template: template,
      created_at: 2.days.ago,
      published_by: admin_user
    )
    newer = Spree::EmailTemplateRevision.create!(
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      email_template: template,
      created_at: 1.day.ago
    )
    Spree::EmailTemplateRevision.create!(
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      email_template: Spree::EmailTemplate.create!(subject: 'Reset {{ store.name }}',
                                                   body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
                                                   base_subject: 'Reset {{ store.name }}',
                                                   base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
                                                   published_at: Time.current, store: store, key: editable_key, locale: 'de')
    )
    Spree::EmailTemplateRevision.create!(
      subject: 'Reset {{ store.name }}',
      body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
      email_template: Spree::EmailTemplate.create!(locale: 'any', subject: 'Reset {{ store.name }}',
                                                   body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
                                                   base_subject: 'Reset {{ store.name }}',
                                                   base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
                                                   published_at: Time.current, store: spree_stores(:other), key: editable_key)
    )

    get :index, params: { email_template_id: id }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].map { |revision| revision['id'] }).to eq([newer.prefixed_id, older.prefixed_id])
    expect(json_response['data'].last['published_by_type']).to eq('admin_user')
  end

  context 'as a staffer without the email templates permission' do
    let(:staffer) do
      Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
        Spree::RoleUser.create!(
          user: user,
          role: Spree::Role.create!(resource: @default_store, name: 'orders_only', permissions: %w[write_orders])
        )
      end
    end
    let(:headers) do
      { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
    end

    it 'cannot read the history' do
      Spree::EmailTemplateRevision.create!(
        subject: 'Reset {{ store.name }}',
        body: '<mj-section><mj-column><mj-text>Hello</mj-text></mj-column></mj-section>',
        email_template: template
      )

      get :index, params: { email_template_id: id }, as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end
end
