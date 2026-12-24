require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::PaymentMethodsController, type: :controller do
  use_record_fixtures :catalog

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 1') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, as: :json }

      let!(:second_payment_method) { Spree::PaymentMethod::Check.create!(store: store, name: 'Second method') }
      let!(:rules) do
        [payment_method, second_payment_method].map do |method|
          Spree::PaymentMethodRules::CompanyRule.create!(
            payment_method: method
          )
        end
      end
    end

    it 'returns store-scoped payment methods' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |pm| pm['id'] }).to include(payment_method.prefixed_id)
    end

    it 'filters by whether a method is active' do
      inactive = Spree::PaymentMethod::Check.create!(name: 'Check 3', store: store, active: false)

      get :index, params: { q: { active_eq: false } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([inactive.prefixed_id])
    end

    it 'returns payment methods in list order' do
      Spree::PaymentMethod::Check.create!(store: store, name: 'Second method')
      third = Spree::PaymentMethod::Check.create!(store: store, name: 'Third method')
      third.insert_at(1)
      payment_method.insert_at(2)

      get :index, as: :json

      names = json_response['data'].pluck('name')
      expect(names).to eq(['Third method', payment_method.name, 'Second method'])
      expect(json_response['data'].pluck('position')).to eq([1, 2, 3])
    end

    # The add-payment dialog on an order picks from this list.
    context 'as a staffer with the Order manager permissions' do
      let(:staffer) do
        permissions = %w[write_orders write_payments write_fulfillments write_refunds write_gift_cards
                         write_store_credits read_customers read_products]
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |user|
          Spree::RoleUser.create!(
            user: user,
            role: Spree::Role.create!(name: 'order manager', permissions: permissions, resource: store)
          )
        end
      end
      let(:headers) do
        { 'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(staffer, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}" }
      end
      let!(:other_store_method) { Spree::PaymentMethod::Check.create!(name: 'Check 6', store: spree_stores(:other)) }

      before { request.headers['X-Spree-Api-Key'] = nil }

      it "reads the store's payment methods and each one" do
        get :index, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].pluck('id')
        expect(ids).to include(payment_method.prefixed_id)
        expect(ids).not_to include(other_store_method.prefixed_id)

        get :show, params: { id: payment_method.prefixed_id }, as: :json
        expect(response).to have_http_status(:ok)
      end

      it "never sees the provider's setup for agent payments" do
        expect_any_instance_of(Spree::PaymentMethod::Check).not_to receive(:agent_payment_requirements)

        %w[agent_payment_requirements agent_payment_requirements.code].each do |expand|
          get :show, params: { id: payment_method.prefixed_id, expand: expand }, as: :json

          expect(response).to have_http_status(:ok)
          expect(json_response).not_to have_key('agent_payment_requirements')
        end
      end

      it 'cannot change them or list provider types' do
        patch :update, params: { id: payment_method.prefixed_id, name: 'Renamed' }, as: :json
        # The record lookup runs before the permission gate, so it is not found.
        expect(response).to have_http_status(:not_found)
        expect(payment_method.reload.name).not_to eq('Renamed')

        get :types, as: :json
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with a key that manages payments but not settings' do
      let(:payments_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[write_payments]
        )
      end
      let(:headers) { { 'x-spree-api-key' => payments_key.plaintext_token } }

      it 'reads the payment methods but cannot create one' do
        get :index, as: :json
        expect(response).to have_http_status(:ok)
        expect(json_response['data'].pluck('id')).to include(payment_method.prefixed_id)

        post :create, params: { type: 'check', name: 'Cash' }, as: :json
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'when payment method belongs to a different store' do
      let!(:other_store) { spree_stores(:other) }
      let!(:other_payment_method) { Spree::PaymentMethod::Check.create!(name: 'Check 7', store: other_store) }

      it 'is not returned' do
        get :index, as: :json

        expect(json_response['data'].map { |pm| pm['id'] }).not_to include(other_payment_method.prefixed_id)
      end
    end

    context 'when filtering by storefront_visible' do
      let!(:storefront_visible_method) do
        Spree::PaymentMethod::Check.create!(name: 'Check 8', store: store)
      end
      let!(:admin_only_method) do
        Spree::PaymentMethod::Check.create!(name: 'Check 9', store: store, storefront_visible: false)
      end

      it 'returns only storefront-visible methods when q[storefront_visible_eq]=true' do
        get :index, params: { q: { storefront_visible_eq: true } }, as: :json

        ids = json_response['data'].map { |pm| pm['id'] }
        expect(ids).to include(storefront_visible_method.prefixed_id)
        expect(ids).not_to include(admin_only_method.prefixed_id)
      end

      it 'returns only admin-only methods when q[storefront_visible_eq]=false' do
        get :index, params: { q: { storefront_visible_eq: false } }, as: :json

        ids = json_response['data'].map { |pm| pm['id'] }
        expect(ids).to include(admin_only_method.prefixed_id)
        expect(ids).not_to include(storefront_visible_method.prefixed_id)
      end
    end
  end

  describe 'GET #show' do
    it 'returns the payment method' do
      get :show, params: { id: payment_method.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(payment_method.prefixed_id)
    end

    it 'returns rules only when expanded' do
      Spree::PaymentMethodRules::MarketRule.create!(payment_method: payment_method)

      get :show, params: { id: payment_method.prefixed_id }, as: :json
      expect(json_response).not_to have_key('rules')

      get :show, params: { id: payment_method.prefixed_id, expand: 'rules' }, as: :json
      expect(json_response['rules'].sole['type']).to eq('market_rule')
    end

    context 'when the payment method has a :password preference' do
      let!(:payment_method) do
        bogus = Spree::Gateway::Bogus.create!(name: 'Credit Card 1')
        bogus.set_preference(:dummy_secret_key, 'sk_live_super_secret_value')
        bogus.set_preference(:dummy_key, 'pk_live_visible_key')
        bogus.save!
        bogus
      end

      it 'masks the password preference and never leaks the plaintext secret' do
        get :show, params: { id: payment_method.prefixed_id }, as: :json

        secret = json_response.dig('preferences', 'dummy_secret_key')
        expect(secret).to start_with(Spree::Preferences::Masking::TOKEN)
        expect(secret).to eq(Spree::Preferences::Masking.mask('sk_live_super_secret_value'))
        expect(response.body).not_to include('sk_live_super_secret_value')
      end

      it 'returns non-password preferences in plaintext' do
        get :show, params: { id: payment_method.prefixed_id }, as: :json

        expect(json_response.dig('preferences', 'dummy_key')).to eq('pk_live_visible_key')
      end

      it 'masks the password preference in the index response too' do
        get :index, as: :json

        entry = json_response['data'].find { |pm| pm['id'] == payment_method.prefixed_id }
        expect(entry.dig('preferences', 'dummy_secret_key')).to start_with(Spree::Preferences::Masking::TOKEN)
        expect(response.body).not_to include('sk_live_super_secret_value')
      end
    end
  end

  describe 'POST #create' do
    let(:create_params) do
      {
        type: 'check',
        name: 'Check on delivery',
        description: 'Pay by physical check',
        active: true,
        storefront_visible: false
      }
    end

    it 'creates a payment method of the given STI subclass' do
      expect { post :create, params: create_params, as: :json }.
        to change(Spree::PaymentMethod, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['type']).to eq('check')
      expect(json_response['name']).to eq('Check on delivery')

      created = Spree::PaymentMethod.find_by_prefix_id(json_response['id'])
      expect(created.store).to eq(store)
    end

    it 'saves rules sent with the method' do
      channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store)

      rules = [{ type: 'channel_rule', preferences: { channel_ids: [channel.prefixed_id] } }]
      post :create, params: create_params.merge(expand: 'rules', rules: rules), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['rules'].sole).to include('type' => 'channel_rule', 'preferences' => { 'channel_ids' => [channel.prefixed_id] })
    end

    it 'rejects an unknown subclass' do
      post :create, params: create_params.merge(type: 'NotARealClass'), as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('unknown_payment_method_type')
    end
  end

  describe 'PATCH #update' do
    it 'updates the payment method' do
      patch :update, params: { id: payment_method.prefixed_id, name: 'Updated', active: false }, as: :json

      expect(response).to have_http_status(:ok)
      expect(payment_method.reload.name).to eq('Updated')
      expect(payment_method.reload.active).to be false
    end

    it 'replaces the rules with the ones sent' do
      company_rule = Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method)
      Spree::PaymentMethodRules::MarketRule.create!(payment_method: payment_method)

      patch :update, params: {
        id: payment_method.prefixed_id,
        expand: 'rules',
        rules: [{ id: company_rule.prefixed_id, type: 'company_rule', preferences: { company_orders_only: false } },
                { type: 'order_total_rule', preferences: { max_totals: { USD: '500.00' } } }]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['rules'].pluck('type')).to contain_exactly('company_rule', 'order_total_rule')
      expect(company_rule.reload.preferred_company_orders_only).to be(false)
    end

    it 'refuses an unknown rule type and keeps the existing rules' do
      rule = Spree::PaymentMethodRules::CompanyRule.create!(payment_method: payment_method)

      patch :update, params: { id: payment_method.prefixed_id, rules: [{ type: 'not_a_rule' }] }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(payment_method.reload.payment_method_rules).to eq([rule])
    end

    context 'when the payment method has a :password preference' do
      let!(:payment_method) do
        bogus = Spree::Gateway::Bogus.create!(name: 'Credit Card 2')
        bogus.set_preference(:dummy_secret_key, 'sk_live_existing_secret')
        bogus.save!
        bogus
      end

      it 'preserves the existing secret when the submitted value is a masked round-trip' do
        patch :update,
              params: {
                id: payment_method.prefixed_id,
                preferences: { dummy_secret_key: "#{Spree::Preferences::Masking::TOKEN}cret" }
              },
              as: :json

        expect(response).to have_http_status(:ok)
        expect(payment_method.reload.preferred_dummy_secret_key).to eq('sk_live_existing_secret')
      end

      # Spree writes these itself — a secret the provider issued, an id it
      # gave back. They are absent from the schema, so a client writing one
      # is refused and cannot break the signature check that depends on it.
      # A gateway of its own, declaring a real internal preference. Stubbing
      # `preference_internal` on the shared Bogus class would be read by the
      # class-level schema memo as well, caching a schema without its password
      # key for every later example in the process.
      it 'refuses a preference the system owns' do
        gateway_class = Class.new(Spree::Gateway) do
          def self.name = 'InternalPreferenceGateway'

          preference :issued_secret, :password, internal: true
        end
        stub_const('InternalPreferenceGateway', gateway_class)
        allow(Spree::PaymentMethod).to receive(:providers).and_return(
          Spree::PaymentMethod.providers + [gateway_class]
        )
        gateway = gateway_class.create!(store: store, name: 'Issued', preferred_issued_secret: 'whsec_real')

        patch :update,
              params: {
                id: gateway.prefixed_id,
                preferences: { issued_secret: 'whsec_written_by_a_client' }
              },
              as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('invalid_preferences')
        expect(gateway.reload.preferred_issued_secret).to eq('whsec_real')
      end

      it 'replaces the secret when the submitted value is a new plaintext' do
        patch :update,
              params: {
                id: payment_method.prefixed_id,
                preferences: { dummy_secret_key: 'sk_live_brand_new_secret' }
              },
              as: :json

        expect(response).to have_http_status(:ok)
        expect(payment_method.reload.preferred_dummy_secret_key).to eq('sk_live_brand_new_secret')
      end

      it 'still updates non-password preferences alongside a masked password round-trip' do
        patch :update,
              params: {
                id: payment_method.prefixed_id,
                preferences: {
                  dummy_secret_key: "#{Spree::Preferences::Masking::TOKEN}cret",
                  dummy_key: 'pk_live_new_public_key'
                }
              },
              as: :json

        expect(response).to have_http_status(:ok)
        payment_method.reload
        expect(payment_method.preferred_dummy_secret_key).to eq('sk_live_existing_secret')
        expect(payment_method.preferred_dummy_key).to eq('pk_live_new_public_key')
      end
    end
  end

  # `storefront_visible` is the only visibility flag on the wire; the
  # tri-state `display_on` column was dropped in 6.0 (see
  # docs/plans/5.5-6.0-display-on-to-boolean.md).
  describe 'storefront_visible' do
    context 'GET #show' do
      it 'returns false for a backoffice-only method' do
        payment_method.update!(storefront_visible: false)

        get :show, params: { id: payment_method.prefixed_id }, as: :json

        expect(json_response['storefront_visible']).to be false
        expect(json_response).not_to have_key('display_on')
      end

      it 'returns true for a customer-facing method' do
        payment_method.update!(storefront_visible: true)

        get :show, params: { id: payment_method.prefixed_id }, as: :json

        expect(json_response['storefront_visible']).to be true
      end
    end

    context 'PATCH #update' do
      it 'hides the method from the storefront' do
        patch :update,
              params: { id: payment_method.prefixed_id, storefront_visible: false },
              as: :json

        expect(response).to have_http_status(:ok)
        expect(payment_method.reload.storefront_visible).to be false
      end

      it 'shows the method on the storefront' do
        payment_method.update!(storefront_visible: false)

        patch :update,
              params: { id: payment_method.prefixed_id, storefront_visible: true },
              as: :json

        expect(response).to have_http_status(:ok)
        expect(payment_method.reload.storefront_visible).to be true
      end
    end
  end

  describe 'agent payments' do
    let(:unmet_requirement) do
      Spree::AgentPayments::Requirement.new(code: 'profile_missing', status: 'unmet', message: 'Create a profile', url: 'https://example.com/profile')
    end

    it 'refuses to turn agent payments on for a method that does not support them' do
      patch :update, params: { id: payment_method.prefixed_id, agent_payments_enabled: true }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(payment_method.reload.agent_payments_enabled).to be(false)

      get :show, params: { id: payment_method.prefixed_id }, as: :json

      expect(json_response['agent_payments_supported']).to be(false)
    end

    it 'reports the requirements and refuses to turn agent payments on while one is unmet' do
      allow_any_instance_of(Spree::PaymentMethod::Check).to receive(:agent_payments_supported?).and_return(true)
      allow_any_instance_of(Spree::PaymentMethod::Check).to receive(:agent_payment_requirements).and_return([unmet_requirement])

      patch :update, params: { id: payment_method.prefixed_id, agent_payments_enabled: true }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(payment_method.reload.agent_payments_enabled).to be(false)

      get :show, params: { id: payment_method.prefixed_id }, as: :json

      expect(json_response).to include('agent_payments_enabled' => false, 'agent_payments_supported' => true)
      expect(json_response).not_to have_key('agent_payment_requirements')

      get :show, params: { id: payment_method.prefixed_id, expand: 'agent_payment_requirements' }, as: :json

      expect(json_response['agent_payment_requirements']).to eq(
        [{ 'code' => 'profile_missing', 'status' => 'unmet', 'message' => 'Create a profile', 'url' => 'https://example.com/profile' }]
      )
    end

    it 'refuses a switch sent inside preferences' do
      patch :update, params: { id: payment_method.prefixed_id, preferences: { agent_payments_enabled: true } }, as: :json

      expect(payment_method.reload.agent_payments_enabled).to be(false)
    end

    describe 'POST #test_agent_payment' do
      it "reports a failed test payment with the provider's message" do
        allow_any_instance_of(Spree::PaymentMethod::Check).to receive(:test_agent_payment).
          and_return(Spree::AgentPayments::TestPayment.new(status: 'failed', message: 'Card declined'))

        post :test_agent_payment, params: { id: payment_method.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).to eq('succeeded' => false, 'error_message' => 'Card declined')
      end

      it 'says so when the payment method cannot run one' do
        post :test_agent_payment, params: { id: payment_method.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('agent_payment_test_unsupported')
        expect(json_response['error']['message']).to eq(I18n.t('spree.agent_payments.test_unsupported'))
      end

      it "cannot reach another store's payment method" do
        other_method = Spree::PaymentMethod::Check.create!(name: 'Check 10', store: spree_stores(:other))

        post :test_agent_payment, params: { id: other_method.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'soft-deletes the payment method' do
      expect { delete :destroy, params: { id: payment_method.prefixed_id }, as: :json }.
        to change { Spree::PaymentMethod.where(id: payment_method.id).count }.by(-1)

      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'GET #types' do
    it 'returns the available payment provider subclasses' do
      get :types, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      types = json_response['data'].map { |entry| entry['type'] }
      expect(types).to include('bogus', 'store_credit', 'custom_payment_source_method')
    end

    it 'counts the methods of each provider the current store has, keeping their schema' do
      Spree::PaymentMethod::Check.create!(store: store, name: 'Second check')
      Spree::PaymentMethod::Check.create!(name: 'Check 12', store: spree_stores(:other))

      get :types, as: :json

      check = json_response['data'].find { |entry| entry['type'] == 'check' }
      expect(check).to include('installed_count' => 2, 'installed' => true, 'schema' => include('type' => 'object'))
      bogus = json_response['data'].find { |entry| entry['type'] == 'bogus' }
      expect(bogus).to include('installed_count' => 0, 'installed' => false)
    end

    # Bogus declares `preference :dummy_secret_key, :password, default: 'SECRETKEY123'`.
    # The discovery endpoint must not leak the default — that's a secret
    # the gateway author shipped, just like a saved value would be.
    it 'redacts password defaults in each provider\'s schema' do
      get :types, as: :json

      bogus = json_response['data'].find { |entry| entry['type'] == 'bogus' }
      secret_field = bogus['schema']['properties']['dummy_secret_key']
      expect(secret_field).to include('x-spree-secret' => true)
      expect(secret_field).not_to have_key('default')
      expect(response.body).not_to include('SECRETKEY123')
    end

    it 'flags providers backed by a third-party gateway' do
      get :types, as: :json

      third_party = json_response['data'].to_h { |entry| [entry['type'], entry['third_party']] }
      expect(third_party).to include('bogus' => true, 'store_credit' => false, 'custom_payment_source_method' => false)
    end

    it 'exposes the logo and setup guide a provider declares' do
      allow(Spree::Gateway::Bogus).to receive_messages(
        logo_url: 'https://example.com/bogus.png',
        docs_url: 'https://example.com/docs/bogus'
      )

      get :types, as: :json

      bogus = json_response['data'].find { |entry| entry['type'] == 'bogus' }
      expect(bogus).to include('logo_url' => 'https://example.com/bogus.png',
                               'docs_url' => 'https://example.com/docs/bogus')
    end

    context 'with provider gems that ship a top-level Gateway class' do
      # Reproduces the duplicate-key bug from the admin SPA: two providers
      # whose demodulized leaf is `"Gateway"` must still get unique `type`
      # values so the React `<SelectItem key>` is unique and the registry
      # lookup resolves to the right subclass.
      before do
        stub_const('SpreeStripe', Module.new)
        stub_const('SpreeStripe::Gateway', Class.new(Spree::Gateway))
        stub_const('SpreeAdyen', Module.new)
        stub_const('SpreeAdyen::Gateway', Class.new(Spree::Gateway))

        allow(Spree::PaymentMethod).to receive(:providers).and_return(
          [SpreeStripe::Gateway, SpreeAdyen::Gateway, Spree::PaymentMethod::Check]
        )
      end

      it 'exposes a unique `type` for every provider' do
        get :types, as: :json

        types = json_response['data'].reject { |entry| entry['installed'] }.map { |entry| entry['type'] }
        expect(types).to contain_exactly('stripe', 'adyen')
        expect(types).to eq(types.uniq)
      end
    end
  end
end
