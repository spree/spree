require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::SetupController, type: :controller do
  render_views

  describe 'GET #show' do
    context 'when no admin user exists' do
      it 'reports setup as required' do
        get :show, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['setup_required']).to be(true)
      end
    end

    context 'when an admin user exists' do
      before { Spree.admin_user_class.create!(email: 'admin@example.com', password: 'secret123') }

      it 'reports setup as not required' do
        get :show, as: :json

        expect(json_response['setup_required']).to be(false)
      end
    end
  end

  describe 'GET #countries' do
    it 'lists countries with their derived currency and official locales' do
      get :countries, as: :json

      expect(response).to have_http_status(:ok)

      countries = json_response['countries']
      switzerland = countries.find { |country| country['iso'] == 'CH' }

      expect(switzerland['currency']).to eq('CHF')
      expect(switzerland['locales']).to include('de', 'fr', 'it')
    end

    it 'offers a regional locale for a language Spree ships only by region' do
      get :countries, as: :json

      china = json_response['countries'].find { |country| country['iso'] == 'CN' }

      expect(china['locales']).to eq(['zh-CN'])
    end

    # A store's locale is a content locale: the storefront and dashboard ship
    # their own translations, so a language Spree has no strings for is
    # still offered. Switzerland speaks Romansh, which Spree does not translate.
    it "offers every official language, whether or not Spree translates it" do
      get :countries, as: :json

      switzerland = json_response['countries'].find { |country| country['iso'] == 'CH' }

      expect(switzerland['locales']).to contain_exactly('de', 'fr', 'it', 'rm')
    end

    # Same posture as the rest of the flow: it exists only while the
    # installation is unclaimed.
    it 'is gone once an admin exists' do
      Spree.admin_user_class.create!(email: 'admin@example.com', password: 'secret123')

      get :countries, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'rate limiting' do
    before do
      allow(Rails.cache).to receive(:increment).and_return(Spree::Api::Config[:rate_limit_login] + 1)
    end

    it 'keeps the status and countries reads off the login budget' do
      get :show
      expect(response).to have_http_status(:ok)

      get :countries
      expect(response).not_to have_http_status(:too_many_requests)
    end

    it 'holds token submissions to the login budget' do
      post :create, params: { setup_token: 'guess' }

      expect(response).to have_http_status(:too_many_requests)
      expect(json_response[:error][:code]).to eq('rate_limit_exceeded')
      expect(response.headers['X-RateLimit-Limit']).to eq(Spree::Api::Config[:rate_limit_login].to_s)
    end
  end

  describe 'POST #create' do
    # Read fresh, not through the memoized @default_store: the shared object
    # reloads in an after(:each) that runs inside the previous example's
    # still-open transaction, so it can carry the cleared token forward.
    let(:setup_token) { Spree::Store.default.setup_token }
    let(:valid_params) do
      {
        setup_token: setup_token,
        email: 'owner@example.com',
        password: 'Secret123!',
        password_confirmation: 'Secret123!',
        first_name: 'Olivia',
        last_name: 'Owner',
        store_name: 'My New Store',
        country_code: 'US'
      }
    end

    context 'with a valid token' do
      it 'creates the first admin, adopts the store, spends the token, and signs in' do
        expect {
          post :create, params: valid_params, as: :json
        }.to change(Spree.admin_user_class, :count).by(1)

        expect(response).to have_http_status(:ok)
        expect(json_response['token']).to be_present
        expect(json_response['user']['email']).to eq('owner@example.com')

        user = Spree.admin_user_class.find_by(email: 'owner@example.com')
        expect(user.spree_roles.for_resource(@default_store).exists?).to be(true)
        expect(@default_store.reload.name).to eq('My New Store')
        expect(@default_store.setup_token).to be_nil
        expect(response.cookies['spree_admin_refresh_token']).to be_present
      end

      # The whole point of asking for a country: the store, its market and
      # everything shaped by geography agree on where the shop is.
      it 'provisions the store for the chosen country, deriving the currency' do
        post :create, params: valid_params.merge(country_code: 'de', locale: 'de'), as: :json

        expect(response).to have_http_status(:ok)

        store = @default_store.reload
        expect(store.default_country_code).to eq('DE')
        expect(store.default_currency).to eq('EUR')
        expect(store.default_locale).to eq('de')
        expect(store.default_market.country_codes).to eq(['DE'])
        expect(store.stock_locations.find_by(default: true).country_code).to eq('DE')
        expect(store.delivery_zones.find_by(name: 'Domestic').members.pluck(:country_code)).to eq(['DE'])
      end

      # Setup asks for one language, so it has to reach the back office as
      # well as the storefront — the dashboard reads its own setting.
      it 'puts the back office in the chosen language' do
        post :create, params: valid_params.merge(country_code: 'de', locale: 'de'), as: :json

        expect(response).to have_http_status(:ok)
        expect(@default_store.reload.preferred_admin_locale).to eq('de')
      end

      it 'accepts a currency that differs from the country default' do
        post :create, params: valid_params.merge(country_code: 'PL', locale: 'pl', currency: 'eur'), as: :json

        expect(response).to have_http_status(:ok)

        store = @default_store.reload
        expect(store.default_country_code).to eq('PL')
        expect(store.default_currency).to eq('EUR')
      end

      it 'queues the sample data load into the adopted store only when asked to' do
        expect { post :create, params: valid_params.merge(sample_data: true) }
          .to have_enqueued_job(Spree::SampleData::LoadJob).with(@default_store.id)
      end

      it 'does not queue sample data by default' do
        expect { post :create, params: valid_params }
          .not_to have_enqueued_job(Spree::SampleData::LoadJob)
      end

      it 'refuses an unknown currency and leaves the token usable' do
        post :create, params: valid_params.merge(currency: 'NOTACURRENCY'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(@default_store.reload.setup_token).to be_present
        expect(Spree.admin_user_class.count).to eq(0)
      end

      it 'refuses a locale Spree cannot place and leaves the token usable' do
        post :create, params: valid_params.merge(locale: 'english'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details', 'locale')).to be_present
        expect(@default_store.reload.setup_token).to be_present
      end

      it "defaults the currency to the country's own when none is given" do
        post :create, params: valid_params.merge(country_code: 'DE'), as: :json

        expect(response).to have_http_status(:ok)
        expect(@default_store.reload.default_currency).to eq('EUR')
      end

      it "defaults the locale to the country's own language" do
        post :create, params: valid_params.merge(country_code: 'DE'), as: :json

        expect(response).to have_http_status(:ok)
        expect(@default_store.reload.default_locale).to eq('de')
      end

      # An unknown country is refused before the token is spent, so the
      # operator can correct the typo and try again.
      it 'refuses an unknown country and leaves the token usable' do
        post :create, params: valid_params.merge(country_code: 'ZZ'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(@default_store.reload.setup_token).to be_present
        expect(Spree.admin_user_class.find_by(email: 'owner@example.com')).to be_nil
      end

      it 'refuses a missing country and leaves the token usable' do
        post :create, params: valid_params.except(:country_code), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(@default_store.reload.setup_token).to be_present
        expect(Spree.admin_user_class.count).to eq(0)
      end

      it 'returns 422 with field errors on invalid input' do
        post :create, params: valid_params.merge(password_confirmation: 'nope'), as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(Spree.admin_user_class.count).to eq(0)
        expect(@default_store.reload.setup_token).to be_present
      end
    end

    # The store is always provisioned for US by default; choosing a different
    # country at setup must move everything, not just work on a bare store.
    context 'when changing the country and currency' do
      before do
        Spree::Stores::ProvisionDefaults.call(store: @default_store, country: Spree::Country.by_iso('US'))
        @default_store.stock_locations.find_by(default: true).update!(
          address1: '417 Montgomery St', city: 'San Francisco',
          state_code: 'CA', state_name: 'California', zipcode: '94104'
        )
      end

      it 'moves the whole store to the newly chosen country and currency' do
        post :create, params: valid_params.merge(country_code: 'GB'), as: :json

        expect(response).to have_http_status(:ok)

        store = @default_store.reload
        expect(store.default_country_code).to eq('GB')
        expect(store.default_currency).to eq('GBP')
        expect(store.default_market.country_codes).to eq(['GB'])
        expect(store.default_market.currency).to eq('GBP')

        domestic = store.delivery_zones.find_by(name: 'Domestic')
        international = store.delivery_zones.find_by(name: 'International')
        expect(domestic.members.pluck(:country_code)).to eq(['GB'])
        expect(international.members.where(country_code: 'US')).to exist
        expect(international.members.where(country_code: 'GB')).not_to exist

        expect(store.delivery_methods.find_by(name: 'Standard').calculator.preferred_currency).to eq('GBP')

        location = store.stock_locations.find_by(default: true)
        expect(location.country_code).to eq('GB')
        expect(location.state_code).to be_nil
        expect(location.state_name).to be_nil
        expect(location.address1).to be_nil
      end

      it 'keeps the warehouse address when the chosen country matches it' do
        post :create, params: valid_params, as: :json

        expect(response).to have_http_status(:ok)

        location = @default_store.reload.stock_locations.find_by(default: true)
        expect(location.country_code).to eq('US')
        expect(location.state_code).to eq('CA')
        expect(location.address1).to eq('417 Montgomery St')
      end
    end

    context 'with an invalid token' do
      it 'returns 404 without creating anything' do
        post :create, params: valid_params.merge(setup_token: 'wrong'), as: :json

        expect(response).to have_http_status(:not_found)
        expect(Spree.admin_user_class.count).to eq(0)
      end
    end

    context 'when an admin already exists' do
      before { Spree.admin_user_class.create!(email: 'admin@example.com', password: 'secret123') }

      it 'returns 404 even with a valid token' do
        post :create, params: valid_params, as: :json

        expect(response).to have_http_status(:not_found)
        expect(Spree.admin_user_class.count).to eq(1)
      end
    end

    context 'without a token param' do
      it 'returns 404' do
        post :create, params: valid_params.except(:setup_token), as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when the token is spent between the guard and the write' do
      # Simulates the concurrent-submit race: the pre-lock check passes, then
      # another request completes setup before this one takes the lock.
      it 'returns 404 and creates no second admin' do
        call_count = 0
        allow_any_instance_of(described_class).to receive(:setup_token_usable?).and_wrap_original do |original, *args|
          call_count += 1
          call_count == 1 ? original.call(*args) : false
        end

        post :create, params: valid_params, as: :json

        expect(response).to have_http_status(:not_found)
        expect(Spree.admin_user_class.count).to eq(0)
      end
    end

    context 'when the store has no token' do
      before { @default_store.update_column(:setup_token, nil) }

      it 'returns 404' do
        post :create, params: valid_params.merge(setup_token: 'anything'), as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
