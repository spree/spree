require 'spec_helper'

# A channel that asks visitors to sign in still has to let them create an
# account: read the terms they agree to, and fill in the fields the store asks.
RSpec.describe 'Store API sign-up on a channel that requires a sign-in', type: :request do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:channel) { store.default_channel }
  let(:guest_headers) { { 'X-Spree-Api-Key' => api_key.token, 'X-Spree-Channel' => channel.code } }
  let(:customer_headers) { guest_headers.merge('Authorization' => "Bearer #{jwt_token}") }
  let(:company_registration) { false }

  let!(:terms) { Spree::Policy.create!(owner: store, name: 'Trade Terms', body: 'Goods stay ours until paid.') }

  def define_field(resource_type, key, **attributes)
    create_custom_field_definition(
      store: store, resource_type: resource_type, namespace: 'signup', key: key, label: key.titleize,
      field_type: 'Spree::CustomFields::ShortText', storefront_writable: true, **attributes
    )
  end

  before do
    define_field(Spree.customer_class.name, 'job_title', validations: { required: true })
    define_field('Spree::Company', 'industry', validations: { required: true })
    define_field('Spree::Order', 'delivery_note')
    define_field('Spree::LineItem', 'engraving')
    define_field('Spree::Product', 'material', storefront_writable: false)
    define_field(Spree.customer_class.name, 'loyalty_tier', storefront_writable: false)
    define_field(Spree.customer_class.name, 'credit_risk', storefront_writable: false, storefront_visible: false)

    channel.update!(preferred_storefront_access: 'login_required')
    allow(store).to receive(:preferred_company_registration).and_return(company_registration)
  end

  # Not memoized: an example makes more than one request.
  def data
    response.parsed_body['data']
  end

  def listed_fields(headers, params = {})
    get '/api/v3/store/custom_field_definitions', params: params, headers: headers
    expect(response).to have_http_status(:ok)
    data.pluck('full_key')
  end

  describe 'policies' do
    it 'are open to guests, by list, slug and id' do
      get '/api/v3/store/policies', headers: guest_headers
      expect(response).to have_http_status(:ok)
      expect(data.pluck('slug')).to include(terms.slug)

      [terms.slug, terms.prefixed_id].each do |id|
        get "/api/v3/store/policies/#{id}", headers: guest_headers
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['body']).to include('Goods stay ours')
      end
    end

    it 'hold nothing but the text, whatever a guest asks to expand' do
      get "/api/v3/store/policies/#{terms.slug}", params: { expand: 'custom_fields,owner' }, headers: guest_headers

      expect(response.parsed_body.keys).to match_array(%w[id name slug body body_html updated_at])
    end

    it 'still need a publishable key' do
      get '/api/v3/store/policies', headers: guest_headers.except('X-Spree-Api-Key')

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'custom field definitions' do
    it 'show a guest the customer fields only' do
      expect(listed_fields(guest_headers)).to eq(['signup.job_title'])
      expect(data.sole['validations']).to include('required' => true)
    end

    it 'show a guest no other kind when asked for it' do
      %w[order line_item product company].each do |resource_type|
        expect(listed_fields(guest_headers, q: { resource_type_eq: resource_type })).to be_empty
      end
    end

    context 'when the store takes company registrations' do
      let(:company_registration) { true }

      it 'show a guest the company fields too' do
        expect(listed_fields(guest_headers)).to contain_exactly('signup.job_title', 'signup.industry')
        expect(listed_fields(guest_headers, q: { resource_type_eq: 'company' })).to eq(['signup.industry'])
      end
    end

    it 'show a signed-in customer every field shoppers fill in' do
      expect(listed_fields(customer_headers)).to contain_exactly(
        'signup.job_title', 'signup.industry', 'signup.delivery_note', 'signup.engraving'
      )
    end

    it 'refuse a session that ran out, so the client renews it' do
      expired = Spree::Api::V3::TestingSupport.generate_jwt(user, expiration: -60)

      get '/api/v3/store/custom_field_definitions', headers: guest_headers.merge('Authorization' => "Bearer #{expired}")

      expect(response).to have_http_status(:unauthorized)
    end

    it 'still need a publishable key' do
      get '/api/v3/store/custom_field_definitions', headers: guest_headers.except('X-Spree-Api-Key')

      expect(response).to have_http_status(:unauthorized)
    end

    %w[public prices_hidden company_required].each do |access|
      it "show a guest every field shoppers fill in under #{access}" do
        channel.update!(preferred_storefront_access: access)

        expect(listed_fields(guest_headers)).to contain_exactly(
          'signup.job_title', 'signup.industry', 'signup.delivery_note', 'signup.engraving'
        )
      end
    end
  end

  describe 'caching' do
    let(:paths) { ['/api/v3/store/policies', "/api/v3/store/policies/#{terms.slug}", '/api/v3/store/custom_field_definitions'] }

    it "keeps a guest's answer apart from a customer's" do
      paths.each do |path|
        get path, headers: guest_headers
        expect(response.headers['Cache-Control']).to include('public')
        expect(response.headers['Vary'].split(', ')).to include('Authorization', 'X-Spree-Channel', 'X-Spree-Api-Key')
        etag = response.headers['ETag']

        get path, headers: customer_headers.merge('If-None-Match' => etag)
        expect(response).to have_http_status(:ok)
        expect(response.headers['Cache-Control']).to include('no-store')
      end
    end

    it "answers a guest's revalidation in full once the fields they may see change" do
      get '/api/v3/store/custom_field_definitions', headers: guest_headers
      etag = response.headers['ETag']

      get '/api/v3/store/custom_field_definitions', headers: guest_headers.merge('If-None-Match' => etag)
      expect(response).to have_http_status(:not_modified)

      allow(store).to receive(:preferred_company_registration).and_return(true)
      get '/api/v3/store/custom_field_definitions', headers: guest_headers.merge('If-None-Match' => etag)
      expect(response).to have_http_status(:ok)
      etag = response.headers['ETag']

      channel.update!(preferred_storefront_access: 'public')
      get '/api/v3/store/custom_field_definitions', headers: guest_headers.merge('If-None-Match' => etag)
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'what an account needs' do
    let(:account) do
      { email: 'new-buyer@example.com', password: 'secret123', password_confirmation: 'secret123', terms_of_service: true,
        custom_fields: [{ key: 'signup.job_title', value: 'Buyer' }] }
    end

    it 'is open to guests: the store, its channel, markets, countries and the sign-up itself' do
      %w[store channel markets countries currencies locales].each do |path|
        get "/api/v3/store/#{path}", headers: guest_headers
        expect(response).to have_http_status(:ok), path
      end

      post '/api/v3/store/customers', params: account, headers: guest_headers, as: :json
      expect(response).to have_http_status(:created)
      expect(response.parsed_body['token']).to be_present
    end

    it 'lets a guest ask for a new password' do
      post '/api/v3/store/password_resets', params: { email: user.email }, headers: guest_headers, as: :json

      expect(response).to have_http_status(:accepted)
    end

    it 'lets an invited guest read the invitation and register with it' do
      company = Spree::Company.create!(name: 'Acme Corp', store: store)
      invitation = Spree::CompanyInvitation.create!(company: company, email: 'new-buyer@example.com')

      get "/api/v3/store/company_invitations/#{invitation.token}", headers: guest_headers
      expect(response).to have_http_status(:ok)

      post "/api/v3/store/company_invitations/#{invitation.token}/accept", params: account.except(:email), headers: guest_headers, as: :json
      expect(response).to have_http_status(:created)
    end

    context 'when the store takes company registrations' do
      let(:company_registration) { true }

      it 'lets a guest register a company with the account' do
        company = { name: 'Acme Corp', custom_fields: [{ key: 'signup.industry', value: 'Retail' }] }

        post '/api/v3/store/customers', params: account.merge(company: company), headers: guest_headers, as: :json

        expect(response).to have_http_status(:created)
        expect(response.parsed_body['company']['name']).to eq('Acme Corp')
      end
    end
  end

  it 'keeps everything else closed to guests' do
    product = spree_products(:shirt)

    [
      'products', "products/#{product.slug}", 'products?q[search]=shirt', 'products/filters', 'categories', 'collections', 'sellers',
      'carts', 'orders/order_missing', 'delivery_methods', 'companies', 'wishlists'
    ].each do |path|
      get "/api/v3/store/#{path}", headers: guest_headers
      expect(response).to have_http_status(:unauthorized), path
    end
  end
end
