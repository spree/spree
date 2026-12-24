require 'spec_helper'

describe Spree::AdminUserMailer, type: :mailer do
  let(:store) { @default_store }
  let(:admin_user) do
    Spree.admin_user_class.create!(
      password: 'secret123',
      first_name: 'Ada',
      last_name: 'Admin',
      email: 'admin@example.com'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
  end
  let(:token) { 'secret-reset-token' }

  describe '#password_reset_email' do
    it 'sends to the admin with the store-prefixed subject' do
      message = described_class.password_reset_email(admin_user, token, store)

      expect(message.to).to eq(['admin@example.com'])
      expect(message.subject).to eq("#{store.name} #{I18n.t('spree.admin_user_mailer.password_reset_email.subject')}")
    end

    it 'links with the reset token' do
      message = described_class.password_reset_email(admin_user, token, store)

      expect(email_body(message)).to include("token=#{token}")
    end

    # The token must never land on a storefront, which is where the store URL
    # points.
    it 'falls back to the dashboard reset page' do
      allow(Spree::Stores::DashboardUrl).to receive(:call).with(store: store).and_return('https://admin.example.com')

      message = described_class.password_reset_email(admin_user, token, store)

      expect(email_body(message)).to include("https://admin.example.com/reset-password?token=#{token}")
    end

    it 'prefers the redirect URL when the API validated one (dashboard SPA)' do
      message = described_class.password_reset_email(admin_user, token, store, redirect_url: 'https://admin.example.com/reset-password')

      expect(email_body(message)).to include("https://admin.example.com/reset-password?token=#{token}")
    end

    context "with the store's published version, made editable for the example" do
      include_context 'with an editable email template'

      it 'sends the store version' do
        Spree::EmailTemplate.create!(
          locale: 'any',
          base_subject: 'Reset {{ store.name }}',
          base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
          published_at: Time.current,
          store: store,
          key: editable_key,
          subject: 'Store subject',
          body: '<mj-section><mj-column><mj-text>Store version</mj-text></mj-column></mj-section>'
        )

        message = described_class.password_reset_email(admin_user, token, store)

        expect(message.subject).to eq('Store subject')
        expect(email_body(message)).to include('Store version')
      end

      it "falls back to Spree's template when the store version fails on real data, reporting the error" do
        Spree::EmailTemplate.create!(
          locale: 'any',
          subject: 'Reset {{ store.name }}',
          base_subject: 'Reset {{ store.name }}',
          base_body: '<mj-section><mj-column><mj-text>Default</mj-text></mj-column></mj-section>',
          published_at: Time.current,
          store: store,
          key: editable_key,
          body: '<mj-section><mj-column><mj-text>{{ 1 | divided_by: 0 }}</mj-text></mj-column></mj-section>'
        )
        allow(Rails.error).to receive(:report)

        message = described_class.password_reset_email(admin_user, token, store)

        expect(email_body(message)).to include("token=#{token}")
        expect(Rails.error).to have_received(:report).with(an_instance_of(Liquid::ZeroDivisionError), anything)
      end
    end

    context "when Spree's own template fails, with no store version" do
      include_context 'with an editable email template'

      it 'raises once, without reporting a store template failure' do
        allow(Spree::Emails::Template).to receive(:new).and_wrap_original do |original, **arguments|
          template = original.call(**arguments)
          allow(template).to receive(:body).and_return('<mj-section><mj-column><mj-text>{{ 1 | divided_by: 0 }}</mj-text></mj-column></mj-section>') if arguments[:key] == editable_key
          template
        end
        allow(Rails.error).to receive(:report)

        expect { described_class.password_reset_email(admin_user, token, store).message }.to raise_error(Liquid::ZeroDivisionError)
        expect(Rails.error).not_to have_received(:report)
      end
    end

    context 'when the admin has a dashboard language set' do
      around do |example|
        previous = I18n.available_locales
        I18n.available_locales = previous | [:pl]
        example.run
      ensure
        I18n.available_locales = previous
      end

      let(:polish_subject) { "#{store.name} #{I18n.t('spree.admin_user_mailer.password_reset_email.subject', locale: :pl)}" }

      # @default_store is shared across the suite — examples that set its
      # admin locale must put it back or they leak into later examples.
      after do
        store.preferred_admin_locale = nil
        store.save!
      end

      it 'renders in the admin selected locale instead of the store default' do
        admin_user.update!(selected_locale: 'pl')

        message = described_class.password_reset_email(admin_user, token, store)

        expect(message.subject).to eq(polish_subject)
      end

      it 'falls back to the store admin locale when the admin has none' do
        store.preferred_admin_locale = 'pl'
        store.save!

        message = described_class.password_reset_email(admin_user, token, store)

        expect(message.subject).to eq(polish_subject)
      end

      it 'prefers the admin selected locale over the store admin locale' do
        store.preferred_admin_locale = 'pl'
        store.save!
        admin_user.update!(selected_locale: 'en')

        message = described_class.password_reset_email(admin_user, token, store)

        expect(message.subject).to eq("#{store.name} #{I18n.t('spree.admin_user_mailer.password_reset_email.subject', locale: :en)}")
      end

      it 'falls back to the store default locale for blank or unavailable values' do
        admin_user.update!(selected_locale: 'xx')

        message = described_class.password_reset_email(admin_user, token, store)

        expect(message.subject).to eq("#{store.name} #{I18n.t('spree.admin_user_mailer.password_reset_email.subject')}")
      end
    end
  end
end
