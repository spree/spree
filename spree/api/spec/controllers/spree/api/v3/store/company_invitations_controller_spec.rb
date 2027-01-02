require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::CompanyInvitationsController, type: :controller do
  render_views

  include_context 'API v3 Store'

  let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial') }
  let!(:invitation) { Spree::CompanyInvitation.create!(company: company, email: 'new@example.com') }

  shared_examples 'explains a token that no longer works' do |verb, action|
    {
      'accepted' => { accepted_at: Time.current },
      'revoked' => { revoked_at: Time.current },
      'expired' => { expires_at: 1.day.ago }
    }.each do |status, attributes|
      it "says a real token is #{status}, and nothing else about it" do
        invitation.update!(attributes)

        public_send(verb, action, params: { token: invitation.token, password: 'Sup3r-secret' }, as: :json)

        expect(response).to have_http_status(:not_found)
        expect(json_response).to eq(
          'error' => {
            'code' => "company_invitation_#{status}",
            'message' => I18n.t("spree.company_invitation_#{status}")
          }
        )
        expect(store.customers.lookup_by_email(invitation.email)).to be_nil
      end
    end

    it "does not tell an unknown token from another store's" do
      other_company = Spree::Company.create!(store: create_store(name: 'Other store', url: 'other.example.com'), name: 'Elsewhere')
      elsewhere = Spree::CompanyInvitation.create!(company: other_company, email: 'new@example.com', expires_at: 1.day.ago)

      bodies = ['nope', elsewhere.token].map do |token|
        public_send(verb, action, params: { token: token, password: 'Sup3r-secret' }, as: :json)
        expect(response).to have_http_status(:not_found)
        json_response
      end

      expect(bodies.uniq.sole.dig('error', 'code')).to eq('record_not_found')
    end
  end

  describe 'GET #show (token lookup, unauthenticated)' do
    before { request.headers.merge!(api_key_headers) }

    it 'shows what is being joined' do
      get :show, params: { token: invitation.token }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['email']).to eq('new@example.com')
      expect(json_response['company_name']).to eq('Acme Industrial')
      expect(json_response['store_name']).to eq(store.name)
      expect(json_response).not_to have_key('token')
    end

    it 'leaves the company out unless it is expanded' do
      get :show, params: { token: invitation.token }, as: :json
      expect(json_response).not_to have_key('company')

      get :show, params: { token: invitation.token, expand: 'company' }, as: :json
      expect(json_response['company']).to include('id' => company.prefixed_id, 'name' => 'Acme Industrial')
    end

    include_examples 'explains a token that no longer works', :get, :show
  end

  describe 'POST #accept' do
    context 'with a registration payload' do
      before { request.headers.merge!(api_key_headers) }

      it 'registers the invited email and lands as a membership' do
        post :accept, params: {
          token: invitation.token,
          first_name: 'Ada', password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret'
        }, as: :json

        expect(response).to have_http_status(:created)
        expect(json_response['id']).to start_with('cmem_')
        expect(json_response['email']).to eq('new@example.com')
        expect(invitation.reload).to be_accepted
      end

      it 'signs the new customer in, as registering does' do
        post :accept, params: { token: invitation.token, password: 'Sup3r-secret' }, as: :json

        customer = invitation.reload.customer
        expect(json_response['user']).to include('id' => customer.prefixed_id, 'email' => 'new@example.com')
        expect(Spree::RefreshToken.active.for_audience('store_api').find_by!(token: json_response['refresh_token']).user).to eq(customer)

        payload = JWT.decode(json_response['token'], nil, false).first
        expect(payload).to include('user_id' => customer.id, 'aud' => 'store_api')
      end

      it 'takes the consents and profile registering takes, but never another email' do
        request.headers['User-Agent'] = 'Storefront/1.0'

        post :accept, params: {
          token: invitation.token, password: 'Sup3r-secret', email: 'someone.else@example.com',
          accepts_email_marketing: true, terms_of_service: true, metadata: { source: 'invite' }
        }, as: :json

        customer = invitation.reload.customer
        expect(customer.email).to eq('new@example.com')
        expect(customer.accepts_email_marketing).to be(true)
        expect(customer.metadata).to eq('source' => 'invite')
        consents = Spree::ConsentRecord.where(owner: customer)
        expect(consents.map { |consent| [consent.purpose, consent.source, consent.ip_address, consent.user_agent] }).to contain_exactly(
          ['terms_of_service', 'registration', '0.0.0.0', 'Storefront/1.0'],
          ['email_marketing', 'registration', '0.0.0.0', 'Storefront/1.0']
        )
      end

      it 'keeps only as much of a long user agent as the consent column holds' do
        request.headers['User-Agent'] = 'Storefront/1.0 ' * 30

        post :accept, params: { token: invitation.token, password: 'Sup3r-secret', terms_of_service: true }, as: :json

        expect(response).to have_http_status(:created)
        expect(Spree::ConsentRecord.find_by!(owner: invitation.reload.customer).user_agent.length).to eq(255)
      end

      context 'when the store requires a customer field' do
        before do
          create_custom_field_definition(
            resource_type: Spree.customer_class.name, label: 'VAT number', store: store, namespace: 'profile', key: 'vat',
            storefront_writable: true, validations: { required: true }
          )
        end

        it 'names it when it is missing, creating no account' do
          post :accept, params: { token: invitation.token, password: 'Sup3r-secret' }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']).to include(
            'code' => 'validation_error', 'details' => { 'custom_fields.profile.vat' => ["can't be blank"] }
          )
          expect(store.customers.lookup_by_email(invitation.email)).to be_nil
          expect(invitation.reload).to be_pending
        end

        it 'saves it with the account' do
          post :accept, params: {
            token: invitation.token, password: 'Sup3r-secret', custom_fields: [{ key: 'profile.vat', value: 'PL123' }]
          }, as: :json

          expect(response).to have_http_status(:created)
          expect(invitation.reload.customer.get_custom_field('profile.vat').value).to eq('PL123')
        end
      end

      it 'explains an invitation withdrawn while it was being accepted' do
        allow(Spree::Company).to receive(:lock).and_wrap_original do |lock|
          Spree::CompanyInvitation.find(invitation.id).revoke!
          lock.call
        end

        post :accept, params: { token: invitation.token, password: 'Sup3r-secret' }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(json_response.dig('error', 'code')).to eq('company_invitation_revoked')
      end

      it 'tells someone who already has an account to sign in' do
        create_customer(email: invitation.email)

        post :accept, params: {
          token: invitation.token, password: 'Sup3r-secret', password_confirmation: 'Sup3r-secret'
        }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['email'].sole).to include('Sign in')
        expect(json_response).not_to include('token', 'refresh_token')
        expect(Spree::RefreshToken.count).to eq(0)
      end

      it 'fails a bad registration and keeps the invitation pending' do
        post :accept, params: { token: invitation.token, password: 'x' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(invitation.reload).to be_pending
      end
    end

    context 'authenticated' do
      before { request.headers.merge!(bearer_headers) }

      it 'binds the invitation to the customer it was addressed to' do
        invitation.update!(email: user.email)

        post :accept, params: { token: invitation.token }, as: :json

        expect(response).to have_http_status(:created)
        expect(invitation.reload.customer).to eq(user)
        expect(company.memberships.sole.customer).to eq(user)
        # They have a session already.
        expect(json_response).not_to include('token', 'refresh_token', 'user')
        expect(Spree::RefreshToken.where(user: user)).to be_empty
      end

      # The token names one person: spending it from an unrelated signed-in
      # account would hand that account standing over the company.
      it 'refuses when the signed-in customer owns a different email' do
        post :accept, params: { token: invitation.token }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(invitation.reload).to be_pending
        expect(company.memberships.reload).to be_empty
      end
    end

    context 'when the token no longer works' do
      before { request.headers.merge!(api_key_headers) }

      include_examples 'explains a token that no longer works', :post, :accept
    end
  end
end
