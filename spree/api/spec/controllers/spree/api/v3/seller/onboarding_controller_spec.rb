require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::OnboardingController, type: :controller do
  render_views

  include_context 'API v3 Seller'

  let(:seller) { Spree::Seller.create!(name: 'Seller 1', status: 'onboarding', store: store) }
  let(:seller_user) do
    Spree.admin_user_class.create!(email: 'seller-staffer@example.com', password: 'secret123').tap { |user| seller.add_user(user) }
  end
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  before do
    store.seller_requirements.destroy_all
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  # The seller is looking at their own checklist to find out what is left to
  # do, so a cached answer is the wrong one here: someone who has just
  # finished with the provider must not be told they have not.
  describe 'the payout account requirement' do
    before do
      Spree::SellerRequirements::PayoutAccount.create!(store: store, name: 'Payout account', required: true)
    end

    it 'asks the provider rather than reading the stamp' do
      expect_any_instance_of(Spree::PayoutProvider::System).to receive(:onboarded?).at_least(:once).and_return(true)

      get :show, as: :json

      expect(response).to have_http_status(:ok)
    end
  end

  describe 'GET #show' do
    it 'reads as finished when the marketplace asks for nothing' do
      get :show, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['progress']).to include('done' => 0, 'total' => 0)
      expect(json_response['requirements']).to eq([])
    end

    # Accepting something they cannot read is not consent — the panel
    # renders this rather than only offering a link away.
    it 'includes the terms the seller is asked to accept' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store, preferred_terms_body: '<p>Be excellent to each other.</p>')

      get :show, as: :json

      terms = json_response['requirements'].find { |row| row['kind'] == 'accept_terms' }
      expect(terms['terms_html']).to include('Be excellent to each other')
    end

    it 'returns the checklist with the seller current standing' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store)
      Spree::SellerRequirements::BillingAddress.create!(store: store)
      seller.update!(terms_accepted_at: Time.current)

      get :show, as: :json

      expect(json_response['status']).to eq('onboarding')
      expect(json_response['progress']).to include('done' => 1, 'total' => 2)

      terms, billing = json_response['requirements'].sort_by { |r| r['position'] }
      expect(terms).to include('kind' => 'accept_terms', 'status' => 'complete', 'blocking' => false)
      expect(billing).to include('kind' => 'billing_address', 'status' => 'incomplete', 'blocking' => true)
    end

    # The id is what the panel posts a submission against, so losing it to a
    # value-object/serializer mismatch would be silent and fatal.
    it 'carries the requirement id each line acts on' do
      requirement = Spree::SellerRequirements::Document.create!(name: 'Document 1', store: store)

      get :show, as: :json

      expect(json_response['requirements'].first['id']).to eq(requirement.prefixed_id)
    end

    # One requirement row per document, so the panel can offer to create
    # exactly the policy asked for rather than making the seller retype it.
    it 'names the document a policy requirement asks for' do
      Spree::SellerRequirements::Policy.create!(store: store, name: 'Shipping Policy')

      get :show, as: :json

      line = json_response['requirements'].find { |r| r['kind'] == 'policy' }
      expect(line['name']).to eq('Shipping Policy')
      expect(line['required_policy_name']).to eq('Shipping Policy')
      expect(line['status']).to eq('incomplete')
    end

    it 'tracks two required documents as two separate lines' do
      Spree::SellerRequirements::Policy.create!(store: store, name: 'Shipping Policy')
      Spree::SellerRequirements::Policy.create!(store: store, name: 'Returns Policy')
      seller.policies.create!(name: 'Returns Policy', body: '<p>Send it back.</p>')

      get :show, as: :json

      lines = json_response['requirements'].select { |r| r['kind'] == 'policy' }
      expect(lines.map { |l| [l['required_policy_name'], l['status']] }).to contain_exactly(
        ['Shipping Policy', 'incomplete'], ['Returns Policy', 'complete']
      )
    end

    # Naming a seller they do not belong to resolves no `current_seller` at
    # all, so the request is refused before any checklist is read — there is
    # no path here that reads another seller's requirements.
    it "shows another seller's checklist to nobody" do
      other = Spree::Seller.create!(name: 'Seller 2', status: 'onboarding', store: store)
      request.headers['X-Spree-Seller-Id'] = other.prefixed_id

      get :show, as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'the fields a requirement asks for' do
    let(:legal_form) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        storefront_visible: true,
        resource_type: 'Spree::Seller',
        key: 'legal_form',
        label: 'Legal form',
        field_type: 'choice',
        validations: { choices: [{ value: 'ltd', label: 'Limited company' },
                                 { value: 'sole', label: 'Sole trader' }] }
      )
    end
    let(:delivery_areas) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        storefront_visible: true,
        resource_type: 'Spree::Seller',
        key: 'areas',
        label: 'Delivery areas',
        field_type: 'choice',
        validations: { multiple: true, choices: [{ value: 'eu', label: 'Europe' }] }
      )
    end
    let(:founded_on) do
      Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        storefront_visible: true,
        resource_type: 'Spree::Seller',
        key: 'founded_on',
        label: 'Founded on',
        field_type: 'date',
        validations: { required: true, max: '2026-01-01' }
      )
    end

    before do
      Spree::SellerRequirements::RequiredCustomFields.create!(
        store: store
      ).custom_field_definitions << [legal_form, delivery_areas, founded_on]
    end

    it 'carries each field\'s type and rules, so the panel renders its own input' do
      get :show, as: :json

      fields = json_response['requirements'].first['custom_fields'].index_by { |field| field['key'] }
      expect(fields['custom.legal_form']).to include('field_type' => 'choice')
      expect(fields['custom.legal_form']['validations']['choices']).to eq(
        [{ 'value' => 'ltd', 'label' => 'Limited company' }, { 'value' => 'sole', 'label' => 'Sole trader' }]
      )
      expect(fields['custom.areas']['validations']).to include('multiple' => true)
      expect(fields['custom.founded_on']['validations']).to include('required' => true, 'max' => '2026-01-01')
    end

    it 'reads labels and choice labels in the seller\'s language' do
      configure_supported_locales(store, %w[en de])
      legal_form.upsert_translations('de' => { 'label' => 'Rechtsform' })
      legal_form.choices.first.upsert_translations('de' => { 'label' => 'GmbH' })
      delivery_areas.choices.first.upsert_translations('de' => { 'label' => 'Europa' })
      request.headers['x-spree-locale'] = 'de'

      get :show, as: :json

      fields = json_response['requirements'].first['custom_fields'].index_by { |field| field['key'] }
      expect(fields['custom.legal_form']['label']).to eq('Rechtsform')
      expect(fields['custom.legal_form']['validations']['choices'].pluck('label')).to eq(['GmbH', 'Sole trader'])
      expect(fields['custom.areas']['validations']['choices'].pluck('label')).to eq(['Europa'])
      expect(fields['custom.founded_on']['label']).to eq('Founded on')
    end
  end

  describe 'POST #submit_for_review' do
    it 'moves the seller to ready_for_review once the checklist is met' do
      Spree::SellerRequirements::AcceptTerms.create!(store: store)
      seller.update!(terms_accepted_at: Time.current)

      post :submit_for_review, as: :json

      expect(response).to have_http_status(:ok)
      expect(seller.reload).to be_ready_for_review
      expect(json_response['status']).to eq('ready_for_review')
    end

    # A bare "not ready" leaves the seller guessing which of eight things it
    # meant, so the refusal names what is outstanding.
    it 'refuses while something required is outstanding, naming it' do
      Spree::SellerRequirements::BillingAddress.create!(store: store)

      post :submit_for_review, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to match(/billing address/i)
      expect(seller.reload).to be_onboarding
    end
  end

  describe 'POST #payout_account' do
    let(:urls) { { refresh_url: 'https://panel/onboarding', return_url: 'https://panel/onboarding?done=1' } }

    # An operator settling by hand collects bank details themselves, so there
    # is nowhere to send the seller.
    # The panel has to tell "hosts nothing" from "the request failed".
    it 'answers with no link when the provider hosts no onboarding' do
      post :payout_account, params: urls, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['url']).to be_nil
    end

    context 'with a provider that hosts its own onboarding' do
      before do
        allow_any_instance_of(Spree::PayoutProvider::System).to receive(:onboarding_url).
          and_return('https://provider.example/setup/abc')
      end

      it 'answers with a fresh link' do
        post :payout_account, params: urls, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['url']).to eq('https://provider.example/setup/abc')
      end

      # The panel says where to come back to, within its own origin.
      it 'sends back an address the panel actually serves' do
        panel = Spree::Sellers::PanelUrl.call(store: store)

        expect_any_instance_of(Spree::PayoutProvider::System).to receive(:onboarding_url).
          with(anything, hash_including(return_url: "#{panel}/onboarding")).
          and_return('https://provider.example/setup/abc')

        post :payout_account,
             params: { refresh_url: "#{panel}/onboarding", return_url: "#{panel}/onboarding" },
             as: :json
      end

      # A seller could otherwise turn the marketplace's genuine provider flow
      # into a redirect to a page of their choosing, which is a convincing
      # place to ask somebody for their details.
      it 'refuses to send the seller somewhere else entirely' do
        panel = Spree::Sellers::PanelUrl.call(store: store)

        expect_any_instance_of(Spree::PayoutProvider::System).to receive(:onboarding_url).
          with(anything, hash_including(return_url: panel)).
          and_return('https://provider.example/setup/abc')

        post :payout_account,
             params: { refresh_url: 'https://evil.test/steal', return_url: 'https://evil.test/steal' },
             as: :json
      end

      it 'reports a provider that refuses rather than raising' do
        allow_any_instance_of(Spree::PayoutProvider::System).to receive(:onboarding_url).
          and_raise(Spree::Core::GatewayError, 'not configured')

        post :payout_account, params: urls, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end
end
