require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::StoreController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  # `@default_store` is a shared in-memory object across the suite; reload it
  # so each example starts from the persisted state and isn't tripped up by
  # AR change tracking from earlier rolled-back updates.
  before { store.reload }
  before { request.headers.merge!(headers) }

  describe 'GET #show' do
    subject { get :show, as: :json }

    it 'returns ok' do
      subject
      expect(response).to have_http_status(:ok)
    end

    # `url` is where customer links point; `storefront_url` is the setting
    # itself, so an unset one is null rather than the fallback.
    it 'returns the storefront url setting as stored, not its fallback' do
      allow_any_instance_of(Spree::Store).to receive(:preferred_storefront_url).and_return(nil)

      subject

      expect(json_response['storefront_url']).to be_nil
      expect(json_response['url']).to be_present
    end

    # The dashboard shell (store name, logo, timezone, currencies, locales)
    # can't render without this, so reading the store is not gated on the
    # settings permission — only writing is.
    context 'as a staffer without any settings permission' do
      let(:staffer) do
        create(:admin_user, :without_admin_role).tap do |user|
          create(:role_user, user: user,
                             role: create(:role, name: 'orders_only', permissions: %w[write_orders]))
        end
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end

      it 'still reads the store' do
        subject
        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq(store.name)
      end

      it 'cannot update it' do
        patch :update, params: { name: 'Renamed' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(store.reload.name).not_to eq('Renamed')
      end
    end

    # The shell-data exemption is JWT-only: a scope-limited integration key
    # has no business reading operational settings (support/notification
    # emails, routing) it was never granted, so secret keys still need
    # `read_settings`.
    context 'via a secret API key without a settings scope' do
      let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: %w[read_orders]) }
      let(:headers) { { 'x-spree-api-key' => secret_api_key.plaintext_token } }

      it 'is denied' do
        subject
        expect(response).to have_http_status(:forbidden)
        expect(json_response['error']['details']['required_scope']).to eq('read_settings')
      end

      it 'cannot update it' do
        patch :update, params: { name: 'Renamed' }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'via a secret API key with the settings scope' do
      let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: %w[read_settings]) }
      let(:headers) { { 'x-spree-api-key' => secret_api_key.plaintext_token } }

      it 'reads the store' do
        subject
        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq(store.name)
      end
    end

    it 'serializes the prefixed id, not the raw integer DB id' do
      # Regression: a previous version of the serializer listed `:id` in
      # `attributes`, which overrode `BaseSerializer#id` and exposed the
      # raw integer primary key.
      subject
      expect(json_response['id']).to eq(store.prefixed_id)
      expect(json_response['id']).to start_with('store_')
      expect(json_response['id']).not_to eq(store.id)
      expect(json_response['id']).not_to eq(store.id.to_s)
    end

    it 'returns the store name' do
      subject
      expect(json_response['name']).to eq(store.name)
    end

    context 'when the store has no allowed origins' do
      it 'serializes url from storefront_url (falling back to formatted_url)' do
        # Regression: the previous serializer exposed the raw `url` column,
        # not the customer-facing storefront URL.
        subject
        expect(json_response['url']).to eq(store.storefront_url)
        expect(json_response['url']).to eq(store.formatted_url)
      end
    end

    context 'when the store has an allowed origin' do
      before do
        store.allowed_origins.create!(origin: 'https://shop.example.com')
      end

      it 'serializes url from the first allowed origin' do
        subject
        expect(json_response['url']).to eq('https://shop.example.com')
      end
    end

    it 'includes computed default_currency, default_locale, default_country_code and supported lists' do
      subject
      expect(json_response).to include(
        'default_currency' => store.default_currency,
        'default_locale' => store.default_locale,
        'default_country_code' => store.default_country_code
      )
      expect(json_response['supported_currencies']).to be_an(Array)
      expect(json_response['supported_locales']).to be_an(Array)
    end

    it 'exposes the full canonical set of translatable locales' do
      subject
      expect(json_response['available_locales']).to eq(Spree::Locales::ALL)
      # Locales a store can adopt even if not yet in supported_locales.
      expect(json_response['available_locales']).to include('pt-BR', 'zh-CN', 'en-GB')
    end

    it 'exposes the email-section attributes' do
      subject
      expect(json_response).to include(
        'mail_from_address' => store.mail_from_address,
        'customer_support_email' => store.customer_support_email,
        'new_order_notifications_email' => store.new_order_notifications_email,
        'send_consumer_transactional_emails' => store.preferred_send_consumer_transactional_emails
      )
      expect(json_response).to have_key('mailer_logo_url')
    end

    it 'exposes the storefront-access gating defaults' do
      subject
      expect(json_response).to include(
        'storefront_access' => store.preferred_storefront_access,
        'guest_checkout' => store.preferred_guest_checkout
      )
    end

    context 'without authentication' do
      let(:headers) { {} }

      it 'returns unauthorized' do
        subject
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'PATCH #update' do
    subject { patch :update, params: params, as: :json }

    context 'with the Agentic channel' do
      # A store of its own, so the shared default store is never changed.
      let(:store) { create(:store) }
      let(:channel) { create(:channel, store: store) }

      before { store.add_user(admin_user) }
      let(:params) { { agentic_channel_id: channel.prefixed_id, expand: 'agentic_channel' } }

      it 'points the store at the channel and returns it' do
        subject

        expect(store.reload.agentic_channel).to eq(channel)
        expect(json_response['agentic_channel_id']).to eq(channel.prefixed_id)
        expect(json_response.dig('agentic_channel', 'id')).to eq(channel.prefixed_id)
      end

      it "refuses another store's channel" do
        params[:agentic_channel_id] = create(:channel, store: create(:store)).prefixed_id

        subject

        expect(response).to have_http_status(:not_found)
        expect(store.reload.agentic_channel).not_to eq(channel)
      end

      it 'clears it with null' do
        params[:agentic_channel_id] = nil

        subject

        expect(store.reload.agentic_channel).to be_nil
      end
    end

    context 'with valid params' do
      let(:params) { { name: 'Renamed Store' } }

      it 'updates the store and returns ok' do
        subject
        expect(response).to have_http_status(:ok)
        expect(store.reload.name).to eq('Renamed Store')
      end

      it 'returns the prefixed id in the response (not the raw DB id)' do
        subject
        expect(json_response['id']).to eq(store.prefixed_id)
        expect(json_response['id']).to start_with('store_')
      end

      it 'returns the storefront_url in the url field' do
        subject
        expect(json_response['url']).to eq(store.reload.storefront_url)
      end
    end

    context 'with SEO params' do
      let(:params) { { seo_title: 'Fresh Coffee Beans', meta_description: 'Roasted every morning', meta_keywords: 'coffee, beans' } }

      it 'saves them and returns them' do
        subject

        expect(response).to have_http_status(:ok)
        expect(json_response['seo_title']).to eq('Fresh Coffee Beans')
        expect(json_response['meta_description']).to eq('Roasted every morning')
        expect(json_response['meta_keywords']).to eq('coffee, beans')
        expect(store.reload.seo_title).to eq('Fresh Coffee Beans')
        expect(store.meta_keywords).to eq('coffee, beans')
      end

      context 'when the request resolves to a non-default locale' do
        before do
          configure_supported_locales(store, %w[en de])
          store.upsert_translations('de' => { 'seo_title' => 'Frische Kaffeebohnen' })
          request.headers['x-spree-locale'] = 'de'
        end

        after { I18n.locale = :en }

        it 'writes the default-language value and leaves the translation alone' do
          subject

          expect(json_response['seo_title']).to eq('Fresh Coffee Beans')
          expect(Mobility.with_locale(:en) { store.reload.seo_title }).to eq('Fresh Coffee Beans')
          expect(Mobility.with_locale(:de) { store.reload.seo_title(fallback: false) }).to eq('Frische Kaffeebohnen')
        end
      end
    end

    context 'with social accounts' do
      let(:params) { { facebook: 'https://facebook.com/coffee', twitter: 'coffee', instagram: 'coffee.beans' } }
      let(:saved) { params.stringify_keys }

      it 'saves them and returns them' do
        subject

        expect(response).to have_http_status(:ok)
        expect(json_response).to include(saved)
        expect(store.reload.slice(:facebook, :twitter, :instagram)).to eq(saved)
      end
    end

    context 'with the low stock threshold' do
      let(:params) { { low_stock_threshold: 12 } }

      it 'saves it and returns it' do
        subject
        expect(response).to have_http_status(:ok)
        expect(json_response['low_stock_threshold']).to eq(12)
        expect(store.reload.preferred_low_stock_threshold).to eq(12)
      end

      it 'refuses a negative threshold' do
        patch :update, params: { low_stock_threshold: -1 }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'with an attribute an extension opened' do
      let(:params) { { seo_title: 'Extension Title' } }

      before { allow(Spree::Store).to receive(:additional_permitted_attributes).and_return([:seo_title]) }

      it 'saves it' do
        subject
        expect(response).to have_http_status(:ok)
        expect(store.reload.seo_title).to eq('Extension Title')
      end
    end

    context 'with the digital download limits' do
      let(:params) do
        { limit_digital_download_count: false, digital_asset_authorized_clicks: 9,
          limit_digital_download_days: false, digital_asset_authorized_days: 30 }
      end

      it 'saves them' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.preferred_limit_digital_download_count).to be(false)
        expect(store.preferred_digital_asset_authorized_clicks).to eq(9)
        expect(store.preferred_limit_digital_download_days).to be(false)
        expect(store.preferred_digital_asset_authorized_days).to eq(30)
      end
    end

    context 'with a gift card validity' do
      let(:params) { { gift_card_default_validity_days: 365 } }

      it 'saves it and reads it back' do
        subject
        expect(response).to have_http_status(:ok)
        expect(json_response['gift_card_default_validity_days']).to eq(365)
        expect(store.reload.preferred_gift_card_default_validity_days).to eq(365)
      end
    end

    context 'with invalid params' do
      let(:params) { { name: '' } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end
    end

    context 'with order-numbering params' do
      let(:params) do
        {
          document_number_format: 'random',
          order_number_prefix: 'INV',
          order_number_suffix: '-EU',
          order_number_sequence_start: 5001
        }
      end

      it 'updates the numbering preferences' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.preferred_document_number_format).to eq('random')
        expect(store.preferred_order_number_prefix).to eq('INV')
        expect(store.preferred_order_number_suffix).to eq('-EU')
        expect(store.preferred_order_number_sequence_start).to eq(5001)
      end

      it 'exposes them in the response' do
        subject
        expect(json_response['order_number_prefix']).to eq('INV')
      end

      it 'reports that numbering has not started yet' do
        subject
        expect(json_response['order_number_sequence_started']).to be(false)
      end

      context 'once the counter has issued a number' do
        before { Spree::NumberSequence.next_value(store: store, resource_type: 'order') }

        it 'reports the started flag' do
          # Prefix stays editable after numbering starts — only the start locks.
          patch :update, params: { order_number_prefix: 'INV' }, as: :json
          expect(response).to have_http_status(:ok)
          expect(json_response['order_number_sequence_started']).to be(true)
        end

        it 'rejects a changed starting value' do
          subject
          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['details']).to have_key('order_number_sequence_start')
        end
      end
    end

    context 'with an unsupported numbering format' do
      let(:params) { { document_number_format: 'roman_numerals' } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'with a prefix containing unsupported characters' do
      let(:params) { { order_number_prefix: 'inv/2026' } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context 'with email-section params' do
      let(:params) do
        {
          mail_from_address: 'mailer@example.com',
          customer_support_email: 'support@example.com',
          new_order_notifications_email: 'ops@example.com',
          send_consumer_transactional_emails: false
        }
      end

      it 'updates the email preferences and addresses' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.mail_from_address).to eq('mailer@example.com')
        expect(store.customer_support_email).to eq('support@example.com')
        expect(store.new_order_notifications_email).to eq('ops@example.com')
        expect(store.preferred_send_consumer_transactional_emails).to eq(false)
      end
    end

    context 'with email branding params' do
      let(:params) { { email_accent_color: '#FF5500', email_font: 'georgia' } }

      it 'saves the colors and font customer emails use' do
        subject
        expect(response).to have_http_status(:ok)
        expect(json_response).to include('email_accent_color' => '#FF5500', 'email_font' => 'georgia')
      end

      context 'with a value that is not a color' do
        let(:params) { { email_accent_color: 'red' } }

        it 'refuses it' do
          subject
          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['details']).to have_key('email_accent_color')
        end
      end
    end

    context 'with an invalid mail_from_address' do
      let(:params) { { mail_from_address: 'not-an-email' } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end
    end

    context 'with storefront-access gating params' do
      let(:params) { { storefront_access: 'login_required', guest_checkout: false } }

      it 'updates the store-wide gating defaults' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.preferred_storefront_access).to eq('login_required')
        expect(store.preferred_guest_checkout).to eq(false)
      end
    end

    context 'with a pre-6.0 preferred_ key' do
      let(:params) { { preferred_guest_checkout: false } }

      it 'ignores it: the Admin API takes the setting under its own name' do
        expect { subject }.not_to(change { store.reload.preferred_guest_checkout })
        expect(response).to have_http_status(:ok)
      end
    end

    context 'with address params' do
      let(:params) { { company_field_enabled: true, address_requires_phone: true } }

      it 'updates the address settings' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.preferred_company_field_enabled).to eq(true)
        expect(store.preferred_address_requires_phone).to eq(true)
      end
    end

    context 'with commerce behavior params' do
      let(:params) do
        {
          capture_method: 'on_dispatch',
          track_inventory_levels: false,
          show_products_without_price: true
        }
      end

      it 'updates the store-scoped commerce settings' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.preferred_capture_method).to eq('on_dispatch')
        expect(store.preferred_track_inventory_levels).to eq(false)
        expect(store.preferred_show_products_without_price).to eq(true)
      end
    end

    context 'with marketplace params' do
      let(:params) do
        {
          auto_approve_sellers: true,
          auto_approve_seller_products: true,
          send_seller_transactional_emails: false,
          default_commission_tax_rate: '0.23'
        }
      end

      it 'updates the marketplace settings' do
        subject
        expect(response).to have_http_status(:ok)
        store.reload
        expect(store.preferred_auto_approve_sellers).to eq(true)
        expect(store.preferred_auto_approve_seller_products).to eq(true)
        expect(store.preferred_send_seller_transactional_emails).to eq(false)
        expect(store.preferred_default_commission_tax_rate).to eq(0.23)
      end
    end

    # The rate is a fraction, so a percentage typed straight in would bill
    # more tax than fee.
    context 'with a commission tax rate above 1' do
      let(:params) { { default_commission_tax_rate: '23' } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end
    end

    context 'with a time zone' do
      let(:params) { { timezone: 'Eastern Time (US & Canada)' } }

      it 'stores its IANA name' do
        subject
        expect(response).to have_http_status(:ok)
        expect(json_response['timezone']).to eq('America/New_York')
      end

      context 'that names no time zone' do
        let(:params) { { timezone: 'Mars/Olympus_Mons' } }

        it 'returns a validation error' do
          subject
          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['details']).to have_key('timezone')
        end
      end
    end

    context 'with an admin language' do
      let(:params) { { admin_locale: 'pt_br' } }

      it 'stores its listed spelling' do
        subject
        expect(json_response['admin_locale']).to eq('pt-BR')
      end

      context 'that is null' do
        let(:params) { { admin_locale: nil } }

        it 'accepts it as no override' do
          subject
          expect(response).to have_http_status(:ok)
          expect(json_response['admin_locale']).to be_blank
        end
      end

      context 'that Spree does not list' do
        let(:params) { { admin_locale: 'klingon' } }

        it 'returns a validation error' do
          subject
          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['details']).to have_key('admin_locale')
        end
      end
    end

    context 'with an invalid storefront_access value' do
      let(:params) { { storefront_access: 'nonsense' } }

      it 'returns a validation error' do
        subject
        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
      end
    end

    context 'without authentication' do
      let(:headers) { {} }
      let(:params) { { name: 'Renamed Store' } }

      it 'returns unauthorized' do
        subject
        expect(response).to have_http_status(:unauthorized)
      end
    end

    # Regression: StoreController inherits from Admin::BaseController (the
    # non-resource branch). Its scope guard once ran before authenticate_admin!
    # resolved the API key, so it short-circuited on a nil key and every
    # API-key caller could rewrite store settings without write_settings.
    context 'authenticated with a secret API key' do
      include_context 'API v3 Admin'

      let(:secret_api_key) { create(:api_key, :secret, store: store, scopes: scopes) }
      let(:headers) { api_key_headers }
      let(:params) { { name: 'Renamed Store' } }

      context 'lacking the write_settings scope' do
        let(:scopes) { ['read_orders'] }

        it 'denies the write with the required scope' do
          subject
          expect(response).to have_http_status(:forbidden)
          expect(json_response['error']['details']['required_scope']).to eq('write_settings')
          expect(store.reload.name).not_to eq('Renamed Store')
        end
      end

      context 'carrying the write_settings scope' do
        let(:scopes) { ['write_settings'] }

        it 'allows the write' do
          subject
          expect(response).to have_http_status(:ok)
          expect(store.reload.name).to eq('Renamed Store')
        end
      end
    end
  end

  describe 'GET #data_sources' do
    it 'lists Spree own engines as available' do
      get :data_sources, as: :json

      expect(response).to have_http_status(:ok)
      pricing = json_response['data']['pricing_providers']
      expect(pricing.map { |row| row['key'] }).to include('internal')
      expect(pricing.find { |row| row['key'] == 'internal' }['available']).to be(true)
    end

    it 'offers the failure policies a merchant can choose between' do
      get :data_sources, as: :json

      expect(json_response['data']['failure_policies']).to contain_exactly('fallback', 'strict')
    end

    # A connector gem's provider is listed but not selectable until its
    # integration is connected, so the dashboard can say why rather than
    # leaving the merchant wondering where their ERP went.
    it 'marks a provider whose integration is not connected as unavailable' do
      needs_credentials = Class.new(Spree::PricingProvider::Base) do
        def self.key = 'acme_erp'
        def self.provider_name = 'Acme ERP'
        def self.integration_class = 'SpreeAcmeErp::Integration'
      end
      Spree.pricing_providers << needs_credentials

      get :data_sources, as: :json

      row = json_response['data']['pricing_providers'].find { |item| item['key'] == 'acme_erp' }
      expect(row['available']).to be(false)
      expect(row).not_to have_key('integration_class')
    ensure
      Spree.pricing_providers.delete(needs_credentials)
    end
  end

  describe 'PATCH #update' do
    it 'saves the chosen providers and policies' do
      patch :update, params: {
        pricing_provider: 'internal',
        inventory_provider: 'internal',
        pricing_provider_failure_policy: 'fallback',
        inventory_provider_failure_policy: 'strict'
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['pricing_provider_failure_policy']).to eq('fallback')
      expect(store.reload.preferred_inventory_provider_failure_policy).to eq('strict')
    end

    it 'reads and writes the routing strategy and payout provider by their shorthand' do
      patch :update, params: { order_routing_strategy: 'rules', payout_provider: 'system' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['order_routing_strategy']).to eq('rules')
      expect(json_response['payout_provider']).to eq('system')
      expect(store.reload.preferred_payout_provider).to eq('Spree::PayoutProvider::System')
    end

    it 'refuses a policy that is neither falling back nor strict' do
      patch :update, params: { pricing_provider_failure_policy: 'ignore' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
