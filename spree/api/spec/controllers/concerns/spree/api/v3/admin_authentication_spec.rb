require 'spec_helper'

# Covers AdminAuthentication using TaxCategoriesController as a representative
# Admin::ResourceController — the mechanic applies to every admin endpoint.
RSpec.describe Spree::Api::V3::Admin::TaxCategoriesController, type: :controller do
  render_views

  include_context 'API v3 Admin'

  let!(:tax_category) { Spree::TaxCategory.create!(name: 'Standard') }

  describe 'secret API key authentication' do
    context 'with a valid key' do
      before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

      it 'authenticates and resolves to the ApiKeyAbility' do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
        expect(controller.send(:current_api_key)).to eq(secret_api_key)
        expect(controller.send(:current_ability)).to be_a(Spree::ApiKeyAbility)
      end
    end

    context 'with no key and no JWT' do
      it 'returns 401' do
        get :index, as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'with an unknown key' do
      before { request.headers['X-Spree-Api-Key'] = 'sk_does_not_exist' }

      it 'returns 401' do
        get :index, as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when the key belongs to a different store' do
      let(:other_store) do
        Spree::Store.create!(
          name: 'Other Store 1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: false,
          code: 'other'
        )
      end
      let(:foreign_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          scopes: ['write_all'],
          store: other_store
        )
      end

      before { request.headers['X-Spree-Api-Key'] = foreign_key.plaintext_token }

      it 'authenticates — the key selects its own store (see Admin::StoreContext)' do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
        expect(controller.send(:current_api_key)).to eq(foreign_key)
      end
    end
  end

  # Regression: +set_resource+ ran before +authenticate_admin!+, so
  # +current_ability+ was the unauthenticated +Spree::Ability+ and
  # +scope.accessible_by+ returned no rows → 404 on show/update/destroy.
  describe 'auth ordering — +authenticate_request!+ runs before +set_resource+' do
    before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

    it 'GET show returns 200 (not 404)' do
      get :show, params: { id: tax_category.prefixed_id }, as: :json
      expect(response).to have_http_status(:ok)
    end

    it 'PATCH update returns 200 (not 404)' do
      patch :update, params: { id: tax_category.prefixed_id, name: 'Reduced' }, as: :json
      expect(response).to have_http_status(:ok)
      expect(tax_category.reload.name).to eq('Reduced')
    end

    it 'DELETE destroy returns 204 (not 404)' do
      delete :destroy, params: { id: tax_category.prefixed_id }, as: :json
      expect(response).to have_http_status(:no_content)
    end

    it 'declares +authenticate_request!+ before +set_resource+ in the callback chain' do
      callbacks = described_class._process_action_callbacks
                                 .select { |c| c.kind == :before }
                                 .map(&:filter)
      auth_index = callbacks.index(:authenticate_request!)
      set_resource_index = callbacks.index(:set_resource)

      expect(auth_index).to be < set_resource_index
    end
  end

  # Replacing the ability class is deprecated, but until its removal in 6.5 a
  # JWT admin must still be authorized by the configured class.
  describe 'custom ability class via Spree::Dependencies' do
    let(:custom_ability_class) do
      Class.new(Spree::Ability) do
        def initialize(user, options = {})
          super
          cannot :manage, Spree::TaxCategory
        end
      end
    end

    before do
      allow(Spree::Deprecation).to receive(:warn)
      stub_const('MyApp::Ability', custom_ability_class)
      Spree::Dependencies.ability_class = 'MyApp::Ability'
      request.headers['Authorization'] = "Bearer #{admin_jwt_token}"
    end

    after { Spree::Dependencies.ability_class = 'Spree::Ability' }

    it 'builds the JWT admin ability from the configured class and enforces its rules' do
      get :show, params: { id: tax_category.prefixed_id }, as: :json

      expect(controller.send(:current_ability)).to be_a(MyApp::Ability)
      expect(controller.send(:current_ability).store).to eq(store)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'touch throttling for secret keys' do
    before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

    context 'when last_used_at is nil' do
      before { secret_api_key.update_column(:last_used_at, nil) }

      it 'enqueues MarkAsUsed' do
        expect { get :index, as: :json }
          .to have_enqueued_job(Spree::ApiKeys::MarkAsUsed).with(secret_api_key.id, instance_of(ActiveSupport::TimeWithZone))
      end
    end

    context 'when last_used_at is older than 1 hour' do
      before { secret_api_key.update_column(:last_used_at, 2.hours.ago) }

      it 'enqueues MarkAsUsed' do
        expect { get :index, as: :json }
          .to have_enqueued_job(Spree::ApiKeys::MarkAsUsed).with(secret_api_key.id, instance_of(ActiveSupport::TimeWithZone))
      end
    end

    context 'when last_used_at is within the last hour' do
      before { secret_api_key.update_column(:last_used_at, 30.minutes.ago) }

      it 'does not enqueue MarkAsUsed' do
        expect { get :index, as: :json }.not_to have_enqueued_job(Spree::ApiKeys::MarkAsUsed)
      end
    end
  end

  describe 'response headers' do
    before { request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token }

    it 'sets Cache-Control: private, no-store on admin responses' do
      get :index, as: :json

      expect(response.headers['Cache-Control']).to eq('private, no-store')
    end
  end
end
