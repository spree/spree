require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::CustomersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  describe 'POST #create' do
    let(:valid_params) do
      {
        email: 'newuser@example.com',
        password: 'password123',
        password_confirmation: 'password123'
      }
    end

    it 'creates a new user' do
      expect {
        post :create, params: valid_params
      }.to change(Spree.customer_class, :count).by(1)

      expect(response).to have_http_status(:created)
    end

    it 'emails a link instead of signing in when the store requires a confirmed email' do
      stub_store_preferences(require_customer_email_confirmation: true)
      expect_any_instance_of(Spree.customer_class).to receive(:publish_event).
        with('customer.email_confirmation_requested', hash_including('confirmation_token'))
      allow_any_instance_of(Spree.customer_class).to receive(:publish_event)

      expect { post :create, params: valid_params }.not_to change(Spree::RefreshToken, :count)

      expect(response).to have_http_status(:created)
      expect(json_response).to include('token' => nil, 'refresh_token' => nil)
      expect(json_response['user']).to include('email' => 'newuser@example.com', 'email_confirmed' => false)
    end

    context 'with custom fields' do
      let!(:gender) do
        create_custom_field_definition(
          resource_type: Spree.customer_class.name,
          label: 'User Preference',
          store: store,
          namespace: 'profile',
          key: 'gender',
          storefront_writable: true,
          validations: { required: true }
        )
      end

      it 'writes them with the account' do
        post :create, params: valid_params.merge(custom_fields: [{ key: 'profile.gender', value: 'female' }]), as: :json

        expect(response).to have_http_status(:created)
        expect(Spree.customer_class.find_by(email: 'newuser@example.com').get_custom_field('profile.gender').value).to eq('female')
      end

      it 'refuses a registration missing a required field, creating no account' do
        gender.update!(label: 'Gender')

        expect { post :create, params: valid_params, as: :json }.not_to change(Spree.customer_class, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']).to eq(
          'code' => 'validation_error',
          'message' => "Gender can't be blank",
          'details' => { 'custom_fields.profile.gender' => ["can't be blank"] }
        )
      end

      it 'names a standard field and every refused custom field in one response' do
        birthday = create_custom_field_definition(
          resource_type: Spree.customer_class.name,
          field_type: 'Spree::CustomFields::Date',
          label: 'Delivery date',
          store: store,
          namespace: 'profile',
          key: 'birthday',
          storefront_writable: true
        )
        params = valid_params.merge(email: 'not-an-email', custom_fields: [{ key: birthday.full_key, value: 'soon' }])

        expect { post :create, params: params, as: :json }.not_to change(Spree.customer_class, :count)
        expect(json_response.dig('error', 'details')).to include(
          'email' => ['is invalid'],
          'custom_fields.profile.gender' => ["can't be blank"],
          'custom_fields.profile.birthday' => ['must be a date in the YYYY-MM-DD format']
        )
      end

      it 'refuses an unknown key, creating no account' do
        params = valid_params.merge(custom_fields: [{ key: 'profile.gender', value: 'female' }, { key: 'profile.tier', value: 'gold' }])

        expect { post :create, params: params, as: :json }.not_to change(Spree.customer_class, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it 'returns a token' do
      post :create, params: valid_params

      expect(json_response['token']).to be_present
    end

    it 'returns user data' do
      post :create, params: valid_params

      expect(json_response['user']).to be_present
      expect(json_response['user']['email']).to eq('newuser@example.com')
    end

    it 'saves first_name and last_name' do
      post :create, params: valid_params.merge(first_name: 'John', last_name: 'Doe')

      expect(response).to have_http_status(:created)
      new_user = Spree.customer_class.find_by(email: 'newuser@example.com')
      expect(new_user.first_name).to eq('John')
      expect(new_user.last_name).to eq('Doe')
    end

    it 'saves phone' do
      post :create, params: valid_params.merge(phone: '+1234567890')

      expect(response).to have_http_status(:created)
      new_user = Spree.customer_class.find_by(email: 'newuser@example.com')
      expect(new_user.phone).to eq('+1234567890')
    end

    it 'saves accepts_email_marketing' do
      post :create, params: valid_params.merge(accepts_email_marketing: true)

      expect(response).to have_http_status(:created)
      new_user = Spree.customer_class.find_by(email: 'newuser@example.com')
      expect(new_user.accepts_email_marketing).to eq(true)
    end

    it 'saves metadata' do
      post :create, params: valid_params.merge(metadata: { source: 'storefront' })

      expect(response).to have_http_status(:created)
      new_user = Spree.customer_class.find_by(email: 'newuser@example.com')
      expect(new_user.metadata).to eq({ 'source' => 'storefront' })
    end

    context 'with a company' do
      let(:company_params) { { name: 'Nowak Tools', registration: { vat_number: 'PL123' } } }

      before { stub_store_preferences(company_registration: true) }

      def register(company: company_params, **params)
        post :create, params: valid_params.merge(company: company, **params), as: :json
      end

      def expect_refused(status, error)
        expect(response).to have_http_status(status)
        expect(json_response['error']).to include(error)
        expect(store.customers.lookup_by_email('newuser@example.com')).to be_nil
        expect(store.companies.where(name: 'Nowak Tools')).to be_empty
      end

      it 'creates both, with the customer as the Admin' do
        register

        expect(response).to have_http_status(:created)
        expect(json_response['token']).to be_present
        expect(json_response['company']).to include('name' => 'Nowak Tools', 'status' => 'pending', 'awaiting_email_confirmation' => true)
        expect(json_response['company']['permissions']).to include('write_company_members')
        founded = store.companies.find_by(name: 'Nowak Tools')
        expect(founded.registered_by.email).to eq('newuser@example.com')
        expect(founded.metadata['registration']).to eq('vat_number' => 'PL123')
      end

      it 'creates both without a session when the store requires a confirmed email' do
        stub_store_preferences(company_registration: true, require_customer_email_confirmation: true)
        requests = 0
        allow_any_instance_of(Spree.customer_class).to receive(:publish_event) do |_customer, name|
          requests += 1 if name == 'customer.email_confirmation_requested'
        end

        register

        expect(response).to have_http_status(:created)
        expect(json_response).to include('token' => nil, 'refresh_token' => nil)
        expect(json_response['company']).to include('name' => 'Nowak Tools', 'awaiting_email_confirmation' => true)
        expect(requests).to eq(1)
      end

      it 'writes and returns the custom fields of the company' do
        create_custom_field_definition(resource_type: 'Spree::Company', label: 'Industry', store: store, namespace: 'profile',
                                       key: 'industry', storefront_writable: true)

        register(company: company_params.merge(custom_fields: [{ key: 'profile.industry', value: 'Construction' }]), expand: 'custom_fields')

        expect(json_response['company']['custom_fields']).to contain_exactly(
          a_hash_including('key' => 'profile.industry', 'value' => 'Construction')
        )
      end

      it 'names what is wrong with the company apart from the account' do
        create_custom_field_definition(resource_type: 'Spree::Company', label: 'Industry', store: store, namespace: 'profile',
                                       key: 'industry', storefront_writable: true, validations: { required: true })

        register(company: { name: '' })

        expect_refused(
          :unprocessable_content,
          'code' => 'validation_error',
          'message' => "Industry can't be blank and Name can't be blank",
          'details' => { 'company.name' => ["can't be blank"], 'company.custom_fields.profile.industry' => ["can't be blank"] }
        )
      end

      it 'refuses both when the store takes no companies' do
        stub_store_preferences(company_registration: false)

        register

        expect_refused(:forbidden, 'code' => 'company_registration_disabled')
      end

      it 'refuses answers that are not a flat form' do
        [{ address: { city: 'Warsaw' } }, 'not-a-hash'].each do |answers|
          register(company: company_params.merge(registration: answers))

          expect_refused(:unprocessable_content, 'details' => { 'company.base' => [a_string_including('Registration answers')] })
        end
      end

      it 'refuses a company that is no object rather than creating the account alone' do
        ['Nowak Tools', '', false, [{ name: 'Nowak Tools' }], {}].each do |company|
          register(company: company)

          expect_refused(:unprocessable_content, 'details' => { 'company.name' => ["can't be blank"] })
        end
      end

      it 'creates the account alone when the company is null' do
        register(company: nil)

        expect(response).to have_http_status(:created)
        expect(json_response).not_to have_key('company')
        expect(store.customers.lookup_by_email('newuser@example.com').companies).to be_empty
      end
    end

    context 'with a matching newsletter subscriber on the current store' do
      it 'links an existing unverified subscriber to the new user without auto-opting them in' do
        subscriber = Spree::NewsletterSubscriber.create!(email: valid_params[:email], store: store)

        post :create, params: valid_params

        expect(response).to have_http_status(:created)
        new_user = Spree.customer_class.find_by(email: valid_params[:email])
        expect(subscriber.reload.customer).to eq(new_user)
        expect(new_user.accepts_email_marketing).to eq(false)
      end

      it 'links an existing verified subscriber and carries the opt-in onto the new user' do
        subscriber = Spree::NewsletterSubscriber.create!(email: valid_params[:email], store: store, verified_at: Time.current)

        # Earlier guest consent should win even when the registration body sends
        # accepts_email_marketing=false.
        post :create, params: valid_params.merge(accepts_email_marketing: false)

        expect(response).to have_http_status(:created)
        new_user = Spree.customer_class.find_by(email: valid_params[:email])
        expect(subscriber.reload.customer).to eq(new_user)
        expect(new_user.accepts_email_marketing).to eq(true)
        expect(json_response['user']['accepts_email_marketing']).to eq(true)
      end
    end

    context 'validation errors' do
      it 'returns validation error for blank email' do
        post :create, params: { email: '', password: 'password123', password_confirmation: 'password123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['email']).to be_present
      end

      it 'returns validation error for duplicate email' do
        existing_user = spree_customers(:jane)
        post :create, params: { email: existing_user.email, password: 'password123', password_confirmation: 'password123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['email']).to be_present
      end

      it 'rejects a blank password without creating a customer or issuing tokens' do
        expect {
          post :create, params: { email: 'nopass@example.com', password: '', password_confirmation: '' }
        }.not_to change(Spree.customer_class, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['password']).to be_present
        expect(json_response).not_to include('token', 'refresh_token')
      end

      it 'rejects an omitted password without creating a customer or issuing tokens' do
        expect {
          post :create, params: { email: 'nopass@example.com' }
        }.not_to change(Spree.customer_class, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['password']).to be_present
        expect(json_response).not_to include('token', 'refresh_token')
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        post :create, params: valid_params

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'GET #show' do
    before do
      request.headers['Authorization'] = "Bearer #{jwt_token}"
    end

    it 'returns the current user' do
      get :show

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(user.prefixed_id)
      expect(json_response['email']).to eq(user.email)
    end

    context "with another store's customer's token" do
      let(:user) { create_customer(email: 'customer1@example.com', store: spree_stores(:other)) }

      it 'is not signed in' do
        get :show

        expect(response).to have_http_status(:unauthorized)
      end
    end

    it 'includes storefront visible custom fields on expand' do
      definition = create_custom_field_definition(
        key: 'custom_field_3',
        label: 'Custom Field',
        resource_type: Spree.customer_class.to_s
      )
      Spree::CustomField.create!(
        type: 'Spree::CustomFields::ShortText',
        resource: user,
        custom_field_definition: definition,
        value: 'public'
      )

      get :show, params: { expand: 'custom_fields' }

      expect(json_response['custom_fields'].pluck('value')).to eq(['public'])
    end

    it 'returns user attributes' do
      get :show

      expect(json_response).to include('id', 'email', 'first_name', 'last_name', 'phone', 'accepts_email_marketing')
    end

    context 'customer groups' do
      it 'exposes current-store group memberships' do
        wholesale_group = Spree::CustomerGroup.create!(store: store, name: 'Wholesale')
        wholesale_group.add_customers([user.id])
        other_store_group = Spree::CustomerGroup.create!(store: spree_stores(:other), name: 'Other Store VIP')
        other_store_group.add_customers([user.id])

        get :show

        names = json_response['customer_groups'].map { |g| g['name'] }
        expect(names).to eq(['Wholesale'])
      end

      it 'is empty when the customer belongs to no groups' do
        get :show

        expect(json_response['customer_groups']).to eq([])
      end

      context 'when the request store is not the default store' do
        let(:store) do
          create_store(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com', default_currency: 'EUR')
        end

        it 'derives currency fallbacks from the request store, not the default store' do
          get :show

          expect(json_response['display_available_store_credit_total']).to start_with('€')
        end

        it 'reads memberships from the request store, not the default store' do
          request_store_group = Spree::CustomerGroup.create!(store: store, name: 'Wholesale')
          request_store_group.add_customers([user.id])
          default_store_group = Spree::CustomerGroup.create!(store: Spree::Store.default, name: 'Default Store VIP')
          default_store_group.add_customers([user.id])

          get :show

          names = json_response['customer_groups'].map { |g| g['name'] }
          expect(names).to eq(['Wholesale'])
        end
      end
    end

    context 'newsletter subscriber' do
      it 'exposes the current store subscriber' do
        subscriber = Spree::NewsletterSubscriber.create!(verified_at: Time.current, customer: user, email: user.email, store: store)

        get :show

        expect(json_response['newsletter_subscriber']['id']).to eq(subscriber.prefixed_id)
      end

      it 'is null when the customer has no subscriber' do
        get :show

        expect(json_response['newsletter_subscriber']).to be_nil
      end

      it 'is null when the only subscriber is on a different store' do
        other_store = spree_stores(:other)
        Spree::NewsletterSubscriber.create!(verified_at: Time.current, customer: create_customer(
          email: 'customer2@example.com',
          store: other_store
        ), email: user.email, store: other_store).
          tap { |legacy| legacy.update_column(:customer_id, user.id) }

        get :show

        expect(json_response['newsletter_subscriber']).to be_nil
      end
    end

    context 'without authentication' do
      before { request.headers['Authorization'] = nil }

      it 'returns unauthorized' do
        get :show

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end
    end

    context 'with invalid token' do
      before { request.headers['Authorization'] = 'Bearer invalid' }

      it 'returns unauthorized' do
        get :show

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end
    end

    context 'with expired token' do
      let(:expired_token) { Spree::Api::V3::TestingSupport.generate_jwt(user, expiration: -1.hour.to_i) }

      before { request.headers['Authorization'] = "Bearer #{expired_token}" }

      it 'returns unauthorized' do
        get :show

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end
    end
  end

  describe 'PATCH #update' do
    before do
      request.headers['Authorization'] = "Bearer #{jwt_token}"
    end

    context 'with custom fields' do
      let!(:gender) do
        create_custom_field_definition(
          resource_type: Spree.customer_class.name,
          label: 'User Preference',
          store: store,
          namespace: 'profile',
          key: 'gender',
          storefront_writable: true,
          validations: { required: true }
        )
      end
      let!(:nickname) do
        create_custom_field_definition(
          resource_type: Spree.customer_class.name,
          label: 'User Preference',
          store: store,
          namespace: 'profile',
          key: 'nickname',
          storefront_writable: true
        )
      end

      before { user.set_custom_field(gender, 'female') }

      it 'writes the named fields and reads them back' do
        patch :update, params: { custom_fields: [{ key: 'profile.nickname', value: 'Jo' }], expand: 'custom_fields' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['custom_fields'].map { |field| [field['key'], field['value']] }).
          to contain_exactly(['profile.gender', 'female'], ['profile.nickname', 'Jo'])
      end

      it 'refuses blanking a required field' do
        patch :update, params: { custom_fields: [{ key: 'profile.gender', value: '' }] }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response.dig('error', 'details')).to eq('custom_fields.profile.gender' => ["can't be blank"])
        expect(user.reload.get_custom_field('profile.gender').value).to eq('female')
      end
    end

    it 'updates the current user first name' do
      patch :update, params: { first_name: 'Updated' }

      expect(response).to have_http_status(:ok)
      expect(user.reload.first_name).to eq('Updated')
    end

    it 'updates multiple fields' do
      patch :update, params: { first_name: 'John', last_name: 'Doe' }

      expect(response).to have_http_status(:ok)
      user.reload
      expect(user.first_name).to eq('John')
      expect(user.last_name).to eq('Doe')
    end

    it 'returns updated user data' do
      patch :update, params: { first_name: 'Updated' }

      expect(json_response['first_name']).to eq('Updated')
    end

    it 'updates phone' do
      patch :update, params: { phone: '+1234567890' }

      expect(response).to have_http_status(:ok)
      expect(user.reload.phone).to eq('+1234567890')
      expect(json_response['phone']).to eq('+1234567890')
    end

    it 'updates accepts_email_marketing' do
      patch :update, params: { accepts_email_marketing: true }

      expect(response).to have_http_status(:ok)
      expect(user.reload.accepts_email_marketing).to eq(true)
      expect(json_response['accepts_email_marketing']).to eq(true)
    end

    it 'updates metadata' do
      patch :update, params: { metadata: { preferred_contact: 'email' } }

      expect(response).to have_http_status(:ok)
      expect(user.reload.metadata).to eq({ 'preferred_contact' => 'email' })
    end

    it 'ignores restricted attributes' do
      patch :update, params: { first_name: 'John', internal_note: 'admin only' }

      expect(response).to have_http_status(:ok)
      user.reload
      expect(user.first_name).to eq('John')
      expect(user.internal_note).to be_nil
    end

    context 'when changing email' do
      it 'requires current_password' do
        patch :update, params: { email: 'new@example.com' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('current_password_invalid')
      end

      it 'rejects wrong current_password' do
        patch :update, params: { email: 'new@example.com', current_password: 'wrongpassword' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('current_password_invalid')
      end

      # Under the login lockout, so a stolen session cannot guess the password.
      it 'counts a wrong current_password towards the lockout' do
        expect {
          patch :update, params: { email: 'new@example.com', current_password: 'wrongpassword' }
        }.to change { user.reload.failed_attempts }.by(1)
      end

      it 'refuses the right current_password while the account is locked' do
        user.update_columns(locked_at: Time.current)

        patch :update, params: { email: 'new@example.com', current_password: 'secret123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(user.reload.email).not_to eq('new@example.com')
      end

      it 'accepts correct current_password' do
        patch :update, params: { email: 'new@example.com', current_password: 'secret123' }

        expect(response).to have_http_status(:ok)
        expect(user.reload.email).to eq('new@example.com')
      end

      it 'does not require current_password when email is unchanged' do
        patch :update, params: { email: user.email, first_name: 'Updated' }

        expect(response).to have_http_status(:ok)
        expect(user.reload.first_name).to eq('Updated')
      end
    end

    context 'when changing password' do
      it 'requires current_password' do
        patch :update, params: { password: 'newpassword123', password_confirmation: 'newpassword123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('current_password_invalid')
      end

      it 'accepts correct current_password' do
        patch :update, params: { password: 'newpassword123', password_confirmation: 'newpassword123', current_password: 'secret123' }

        expect(response).to have_http_status(:ok)
      end

      it 'revokes every refresh token, so a stolen session does not outlive the change' do
        refresh_token = Spree::RefreshToken.create_for(user, audience: 'store_api')

        patch :update, params: { password: 'newpassword123', password_confirmation: 'newpassword123', current_password: 'secret123' }

        expect(response).to have_http_status(:ok)
        expect(Spree::RefreshToken.exists?(refresh_token.id)).to be(false)
      end

      it 'requires current_password for a whitespace or null password' do
        [' ' * 10, nil].each do |password|
          patch :update, params: { password: password }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['code']).to eq('current_password_invalid')
        end
        expect(user.reload.valid_password?('secret123')).to be(true)
      end

      it 'refuses a whitespace or null password even with the current password, and keeps sessions' do
        refresh_token = Spree::RefreshToken.create_for(user, audience: 'store_api')

        [' ' * 10, nil].each do |password|
          patch :update, params: { password: password, password_confirmation: password, current_password: 'secret123' }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
        end
        expect(user.reload.valid_password?('secret123')).to be(true)
        expect(Spree::RefreshToken.exists?(refresh_token.id)).to be(true)
      end

      it 'keeps sessions when only the profile changes' do
        refresh_token = Spree::RefreshToken.create_for(user, audience: 'store_api')

        patch :update, params: { first_name: 'Updated' }

        expect(Spree::RefreshToken.exists?(refresh_token.id)).to be(true)
      end

      it 'updates the profile of a customer class that keeps no password digest' do
        allow_any_instance_of(Spree.customer_class).to receive(:saved_change_to_password_digest?).and_raise(NoMethodError)

        patch :update, params: { first_name: 'Updated' }

        expect(response).to have_http_status(:ok)
        expect(user.reload.first_name).to eq('Updated')
      end
    end

    context 'validation errors' do
      it 'returns errors for blank email with current password' do
        patch :update, params: { email: '', current_password: 'secret123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['email']).to be_present
      end

      it 'returns errors for duplicate email with current password' do
        other_user = spree_customers(:jane)
        patch :update, params: { email: other_user.email, current_password: 'secret123' }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['email']).to be_present
      end
    end

    context 'without authentication' do
      before { request.headers['Authorization'] = nil }

      it 'returns unauthorized' do
        patch :update, params: { first_name: 'Updated' }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
      end
    end
  end
  # Clearing the password blocks a fresh sign-in, but a token issued before the
  # erasure would otherwise keep working until it expired — long enough to
  # write a name and phone back, after which a second erasure is refused as
  # already done.
  describe 'a token issued before the account was erased' do
    before do
      request.headers['Authorization'] = "Bearer #{jwt_token}"
      Spree::Customers::Anonymize.call(customer: user, store: store)
    end

    it 'stops being accepted' do
      get :show

      expect(response).to have_http_status(:unauthorized)
    end

    it 'cannot write the redacted details back' do
      patch :update, params: { first_name: 'Restored' }

      expect(response).to have_http_status(:unauthorized)
      expect(user.reload.first_name).to eq('Redacted')
    end
  end

end
