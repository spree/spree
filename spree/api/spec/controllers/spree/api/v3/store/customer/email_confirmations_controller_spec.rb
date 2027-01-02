require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Customer::EmailConfirmationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:event) { 'customer.email_confirmation_requested' }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    stub_store_preferences(require_customer_email_confirmation: true, customer_email_confirmation_required_since: 1.day.ago.iso8601(6))
  end

  def register_company(customer, in_store: store)
    company = Spree::Company.create!(name: "Company of #{customer.email}", store: in_store, registered_by: customer, status: 'pending')
    Spree::CompanyMembership.create!(company: company, customer: customer, role: company.admin_role)
    company
  end

  describe 'POST #create' do
    it 'asks for the email when a registered company waits for it' do
      register_company(user)
      expect_any_instance_of(Spree.customer_class).to receive(:publish_event).with(event, hash_including('confirmation_token'))

      post :create, params: { email: user.email.upcase }

      expect(response).to have_http_status(:accepted)
    end

    # Whether an address has an account, a company or a confirmed email must
    # not show in the answer.
    it 'answers the same for every address, sending nothing' do
      register_company(user)
      post :create, params: { email: user.email }
      expected = [response.status, response.body]

      confirmed = create_customer(email: 'confirmed@example.com', email_confirmed_at: Time.current)
      register_company(confirmed)
      elsewhere = create_customer(email: 'elsewhere@example.com', store: spree_stores(:other))
      earlier = create_customer(email: 'earlier@example.com', created_at: 2.days.ago)
      expect_any_instance_of(Spree.customer_class).not_to receive(:publish_event).with(event, anything)

      [confirmed.email, elsewhere.email, earlier.email, 'nobody@example.com', '', { a: 'x' }].each do |email|
        post :create, params: { email: email }
        expect([response.status, response.body]).to eq(expected)
      end
    end
  end

  describe 'PATCH #update' do
    let(:token) { user.generate_token_for(:email_confirmation) }

    def confirm(value = token)
      patch :update, params: { id: value }
    end

    def expect_refusal
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('email_confirmation_token_invalid')
    end

    it 'confirms the email without signing anyone in' do
      confirm

      expect(response).to have_http_status(:no_content)
      expect(response.body).to be_empty
      expect(user.reload).to be_email_confirmed
      expect(Spree::RefreshToken.where(user: user)).to be_empty
    end

    it 'refuses a token used before' do
      confirm
      confirm

      expect_refusal
    end

    it 'refuses a token sent to an earlier address' do
      token
      user.update!(email: 'victim@example.com')
      confirm

      expect_refusal
      expect(user.reload).not_to be_email_confirmed
    end

    it 'refuses an expired token' do
      token
      travel(Spree::Config.customer_email_confirmation_expires_in.minutes + 1.second) { confirm }

      expect_refusal
      expect(user.reload).not_to be_email_confirmed
    end

    it "refuses another store's token" do
      other = create_customer(email: 'elsewhere@example.com', store: spree_stores(:other))
      confirm(other.generate_token_for(:email_confirmation))

      expect_refusal
      expect(other.reload).not_to be_email_confirmed
    end

    it 'refuses a password reset token and a made-up one' do
      [user.generate_token_for(:password_reset), 'made-up'].each do |value|
        confirm(value)
        expect_refusal
      end
    end
  end
end
