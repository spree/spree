require 'spec_helper'

class ReplyToProbeMailer < Spree::BaseMailer
  def sample
    mail(to: 'probe@example.com', from: 'from@example.com', subject: 'probe', body: 'body')
  end
end

class FromProbeMailer < Spree::BaseMailer
  def sample
    mail(to: 'probe@example.com', subject: 'probe', body: 'body')
  end
end

class CustomViewsProbeMailer < Spree::BaseMailer
  prepend_view_path Spree::Core::Engine.root.join('spec/fixtures/mailer_views')

  def welcome_email(store)
    @current_store = store
    mail(to: 'probe@example.com', subject: 'Welcome aboard')
  end
end

describe Spree::BaseMailer, type: :mailer do
  use_record_fixtures

  let!(:store) { @default_store }

  describe 'a mailer rendering its own ERB views' do
    let(:html) { CustomViewsProbeMailer.welcome_email(store).body.decoded }

    it "wraps them in Spree's email layout, as before 6.0" do
      expect(html).to include('Welcome', 'Get started', 'https://example.com/start')
      expect(html).to include(store.name, store.support_email_address)
      expect(html).not_to include('<mj-')
    end
  end

  describe '#from_address' do
    subject(:mailer) { described_class.new }

    before { allow(mailer).to receive(:current_store).and_return(store) }

    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        mail_from_address: 'no-reply@example.com'
      )
    end

    it 'returns the store mail from address' do
      expect(mailer.from_address).to eq('no-reply@example.com')
    end
  end

  describe '#reply_to_address' do
    subject(:mailer) { described_class.new }

    before { allow(mailer).to receive(:current_store).and_return(store) }

    context 'when the store has a customer support email' do
      let(:store) do
        Spree::Store.create!(
          name: 'Other Store 2',
          code: 'other-2',
          url: 'other2.example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          customer_support_email: 'support@example.com',
          mail_from_address: 'no-reply@example.com'
        )
      end

      it 'returns the customer support email' do
        expect(mailer.reply_to_address).to eq('support@example.com')
      end
    end

    context 'when the customer support email is blank' do
      let(:store) do
        Spree::Store.create!(
          name: 'Other Store 3',
          code: 'other-3',
          url: 'other3.example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          customer_support_email: '',
          mail_from_address: 'no-reply@example.com'
        )
      end

      it 'falls back to the mail from address' do
        expect(mailer.reply_to_address).to eq('no-reply@example.com')
      end
    end
  end

  describe 'default From header' do
    let!(:store) { @default_store }

    it 'is applied without the mailer passing from explicitly' do
      expect(FromProbeMailer.sample.from).to eq([store.mail_from_address])
    end
  end

  describe 'default Reply-To header' do
    let!(:store) { @default_store }

    it 'is applied without the mailer passing reply_to explicitly' do
      expect(ReplyToProbeMailer.sample.reply_to).to eq([store.customer_support_email])
    end
  end

  describe '#with_store_locale' do
    subject(:mailer) { described_class.new }

    before do
      I18n.enforce_available_locales = false
      store.update!(name: 'Acme', default_locale: 'en')
    end
    after { I18n.enforce_available_locales = true }

    it 'renders the block in the given locale' do
      captured = nil
      mailer.with_store_locale(store, 'de') { captured = I18n.locale }
      expect(captured).to eq(:de)
    end

    # Store#name is translatable; without the store fallbacks active (as in a
    # background job) it returns nil under a non-default locale, blanking the
    # footer. `with_store_locale` activates those fallbacks like a request does.
    it 'activates store translation fallbacks so translatable attributes are not blank' do
      resolved = mailer.with_store_locale(store, 'de') { store.name }
      expect(resolved).to eq('Acme')
    end

    # The base columns hold the locale of the store's default market, whatever
    # the application's own default locale is.
    it "reads the base columns as the default market's locale" do
      german_store = spree_stores(:other)
      german_store.default_market.update!(default_locale: 'de', supported_locales: 'de,en')
      german_store.reload
      product = Spree::Product.create!(
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        name: 'Fahrrad',
        store: german_store
      )
      product.translations.create!(locale: 'en', name: 'Bicycle')

      names = %w[de en].index_with do |locale|
        mailer.with_store_locale(german_store, locale) { Spree::Product.find(product.id).name }
      end

      expect(names).to eq('de' => 'Fahrrad', 'en' => 'Bicycle')
    end

    it 'restores the previous locale and fallbacks afterwards' do
      I18n.locale = :en
      previous_fallbacks = Mobility.store_based_fallbacks
      mailer.with_store_locale(store, 'de') { :noop }
      expect(I18n.locale).to eq(:en)
      expect(Mobility.store_based_fallbacks).to equal(previous_fallbacks)
    end

    it 'defaults to the store default locale when none is given' do
      store.default_market.update!(default_locale: 'fr', supported_locales: 'en,fr')
      captured = nil
      mailer.with_store_locale(store) { captured = I18n.locale }
      expect(captured).to eq(:fr)
    end

    # Regression: the early no-locale return must not touch the thread's
    # fallbacks — clobbering them to nil crashes every later translated read
    # on the same (worker) thread.
    it 'leaves the fallbacks untouched when no locale can be resolved' do
      previous_fallbacks = Mobility.store_based_fallbacks
      mailer.with_store_locale(nil) { :noop }
      expect(Mobility.store_based_fallbacks).to equal(previous_fallbacks)
    end
  end

  describe '#mail store locale fallback' do
    # Subclasses that call `mail` directly without `with_store_locale` — e.g.
    # extension mailers — must still render in the store default locale, as
    # `mail` guaranteed before Spree 5.6 via `set_email_locale`.
    let(:probe_mailer) do
      stub_const('LocaleProbeMailer', Class.new(described_class) do
        cattr_accessor :captured_locale

        def plain_email
          mail(to: 'probe@example.com', from: 'probe@example.com', subject: 'probe') do |format|
            format.text do
              self.class.captured_locale = I18n.locale
              render plain: 'probe'
            end
          end
        end

        def wrapped_email
          with_store_locale(current_store, 'fr') do
            mail(to: 'probe@example.com', from: 'probe@example.com', subject: 'probe') do |format|
              format.text do
                self.class.captured_locale = I18n.locale
                render plain: 'probe'
              end
            end
          end
        end
      end)
    end

    before do
      I18n.enforce_available_locales = false
      store.default_market.update!(default_locale: 'de', supported_locales: 'en,de')
    end

    after { I18n.enforce_available_locales = true }

    it 'renders unwrapped mailers in the store default locale' do
      probe_mailer.plain_email.message
      expect(probe_mailer.captured_locale).to eq(:de)
    end

    it 'does not override an explicit with_store_locale wrapping' do
      probe_mailer.wrapped_email.message
      expect(probe_mailer.captured_locale).to eq(:fr)
    end
  end

  describe 'publishing the event that says an email was sent', events: true do
    let(:order) { spree_orders(:placed) }
    let(:admin) { spree_admin_users(:admin) }

    before do
      stub_const('SentEventProbeMailer', Class.new(described_class) do
        def notice(order, send_mail: true, resend: false)
          publishes_when_sent order, 'order.confirmation_sent', resend: resend
          mail(to: order.email, body: 'body') if send_mail
        end
      end)
    end

    def emails
      order.activities.where(category: 'emails')
    end

    it 'publishes once the mail has left, naming no one for an email Spree sent by itself' do
      Spree::Current.actor = admin
      SentEventProbeMailer.notice(order).deliver_now

      expect(emails.sole).to have_attributes(kind: 'order.confirmation_sent', actor: nil, details: nil)
    end

    it 'names who asked for a resend' do
      sent_by = { 'actor_id' => admin.prefixed_id, 'actor_type' => admin.actor_kind }
      SentEventProbeMailer.with(sent_by: sent_by).notice(order, resend: true).deliver_now

      expect(emails.sole).to have_attributes(actor: admin, details: { 'resend' => true })
    end

    it 'names them when their id and kind are given under symbol keys' do
      SentEventProbeMailer.with(sent_by: { actor_id: admin.prefixed_id, actor_type: admin.actor_kind }).notice(order, resend: true).deliver_now

      expect(emails.sole.actor).to eq(admin)
    end

    it 'publishes nothing when the action sent no mail' do
      SentEventProbeMailer.notice(order, send_mail: false).deliver_now

      expect(emails).to be_empty
    end

    it 'publishes nothing while deliveries are off' do
      SentEventProbeMailer.perform_deliveries = false
      SentEventProbeMailer.notice(order).deliver_now

      expect(emails).to be_empty
    end

    it 'publishes nothing when the delivery fails' do
      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::SMTPServerBusy, 'try again later')

      expect { SentEventProbeMailer.notice(order).deliver_now }.to raise_error(Net::SMTPServerBusy)
      expect(emails).to be_empty
    end

    it 'reports a failure to publish without failing the delivery' do
      allow(order).to receive(:publish_event).and_raise('broken')
      allow(Rails.error).to receive(:report)

      expect { SentEventProbeMailer.notice(order).deliver_now }.to change { ActionMailer::Base.deliveries.count }.by(1)
      expect(Rails.error).to have_received(:report).with(an_instance_of(RuntimeError), hash_including(source: 'spree.emails'))
    end
  end
end
