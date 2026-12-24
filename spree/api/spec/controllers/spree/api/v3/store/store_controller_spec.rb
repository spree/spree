require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::StoreController, type: :controller do
  render_views

  include_context 'API v3 Store'

  let(:store) do
    Spree::Store.create!(
      code: 'other-1',
      url: 'other1.example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      name: 'Coffee Shop',
      default_locale: 'en',
      seo_title: 'Coffee Shop — Fresh Beans',
      meta_description: 'Freshly roasted coffee',
      meta_keywords: 'coffee, beans',
      facebook: 'https://facebook.com/coffeeshop',
      twitter: 'coffeeshop',
      instagram: 'coffeeshop.beans',
      customer_support_email: 'help@coffee.example',
      mail_from_address: 'orders@coffee.example',
      new_order_notifications_email: 'staff@coffee.example'
    )
  end

  before do
    allow(store).to receive(:supported_locales_list).and_return(%w[en de fr])
    store.upsert_translations('de' => { 'seo_title' => 'Kaffeeladen — Frische Bohnen', 'meta_keywords' => 'Kaffee, Bohnen' })
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  after { I18n.locale = :en }

  describe 'GET #show' do
    it 'returns the current store with its default-locale SEO values' do
      get :show

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(store.prefixed_id)
      expect(json_response['name']).to eq('Coffee Shop')
      expect(json_response['seo_title']).to eq('Coffee Shop — Fresh Beans')
      expect(json_response['meta_description']).to eq('Freshly roasted coffee')
      expect(json_response['meta_keywords']).to eq('coffee, beans')
    end

    describe 'storefront_url' do
      it 'is the storefront URL setting' do
        store.update!(preferred_storefront_url: 'https://shop.coffee.example')

        get :show

        expect(json_response['storefront_url']).to eq('https://shop.coffee.example')
      end

      # Spree::Store#storefront_url falls back to an allowed origin, then to
      # the API's own address. Neither is where shoppers buy.
      it 'is null when the setting is blank, whatever origins the store allows' do
        store.update!(preferred_storefront_url: '')
        Spree::AllowedOrigin.create!(store: store, origin: 'https://other.coffee.example')

        get :show

        expect(json_response['storefront_url']).to be_nil
      end
    end

    describe 'server_side_key' do
      it 'is false for a key that is published in a browser' do
        get :show

        expect(json_response['server_side_key']).to be(false)
      end

      it 'is true for a server-side key' do
        request.headers['X-Spree-Api-Key'] = Spree::ApiKey.create!(
          name: 'API key 1',
          key_type: 'publishable',
          server_side: true,
          store: store
        ).token

        get :show

        expect(json_response['server_side_key']).to be(true)
      end
    end

    it 'returns the branding, social accounts and support email' do
      get :show

      expect(json_response).to include(
        'facebook' => 'https://facebook.com/coffeeshop',
        'twitter' => 'coffeeshop',
        'instagram' => 'coffeeshop.beans',
        'customer_support_email' => 'help@coffee.example',
        'logo_url' => nil
      )
    end

    it 'returns the logo as a full URL' do
      store.logo.attach(io: File.open(Spree::Core::Engine.root.join('spec/fixtures/thinking-cat.jpg')), filename: 'logo.jpg')

      get :show

      expect(json_response['logo_url']).to start_with('http').and include('logo.jpg')
    end

    it 'returns the translation for the requested locale' do
      request.headers['x-spree-locale'] = 'de'

      get :show

      expect(json_response['seo_title']).to eq('Kaffeeladen — Frische Bohnen')
      expect(json_response['meta_keywords']).to eq('Kaffee, Bohnen')
    end

    it 'falls back to the default locale for a field without a translation' do
      request.headers['x-spree-locale'] = 'de'

      get :show

      expect(json_response['meta_description']).to eq('Freshly roasted coffee')
    end

    it 'falls back to the default locale for a supported locale with no translations' do
      request.headers['x-spree-locale'] = 'fr'

      get :show

      expect(json_response['seo_title']).to eq('Coffee Shop — Fresh Beans')
    end

    it 'does not expose back-office store settings' do
      get :show

      expect(json_response.keys).to match_array(%w[id name seo_title meta_description meta_keywords logo_url
                                                   facebook twitter instagram customer_support_email
                                                   storefront_url server_side_key])
    end

    context 'with a storefront-visible custom field on the store' do
      let(:definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          resource_type: 'Spree::Store',
          key: 'opening_hours',
          store: store,
          storefront_visible: true
        )
      end

      # A store's own fields are defined in the store of the request.
      before { Spree::Current.set(store: store) { store.set_custom_field(definition, 'Mon to Fri') } }

      it 'returns it when asked to expand custom fields' do
        get :show, params: { expand: 'custom_fields' }

        expect(json_response['custom_fields'].pluck('value')).to eq(['Mon to Fri'])
      end

      # The endpoint stays open on a storefront that asks for a sign-in, for
      # its sign-in wall, so what the merchant wrote waits for the sign-in.
      context 'on a storefront that requires a sign-in' do
        before do
          store.default_channel.update!(preferred_storefront_access: 'login_required')
          request.headers['X-Spree-Channel'] = store.default_channel.code
        end

        it 'keeps it from a guest' do
          get :show, params: { expand: 'custom_fields' }

          expect(response).to have_http_status(:ok)
          expect(json_response).not_to have_key('custom_fields')
        end

        it 'returns it to a signed-in customer' do
          user.update_column(:store_id, store.id)
          request.headers['Authorization'] = "Bearer #{jwt_token}"

          get :show, params: { expand: 'custom_fields' }

          expect(json_response['custom_fields'].pluck('value')).to eq(['Mon to Fri'])
        end
      end
    end
  end
end
