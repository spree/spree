require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::InvitationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_user) do
    Spree.admin_user_class.create!(email: 'seller-staffer@example.com', password: 'secret123').tap { |user| seller.add_user(user) }
  end
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  let!(:invitation) do
    Spree::Invitation.create!(
      resource: seller,
      inviter: seller_user,
      email: 'pending@example.com',
      role: seller.default_user_role
    )
  end

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'GET #index' do
    it 'lists offers nobody has accepted yet' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('email')).to include('pending@example.com')
    end

    # The link is served on its own endpoint, so the listing never carries
    # the token.
    it 'does not expose the acceptance token' do
      get :index, as: :json

      expect(json_response['data'].first).not_to have_key('acceptance_url')
      expect(response.body).not_to include(invitation.token)
    end

    # An accepted invitation is a team member, and the panel lists those
    # separately — showing it here would double-count the person.
    it 'omits invitations that were accepted' do
      invitation.invitee = Spree.admin_user_class.create!(
        password: 'secret123',
        first_name: 'Ada',
        last_name: 'Admin',
        email: invitation.email
      ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
      Spree.invitation_accept_workflow.call(invitation: invitation)

      get :index, as: :json

      expect(json_response['data']).to be_empty
    end

    it "does not list another seller's invitations" do
      other = spree_sellers(:northwind)
      Spree::Invitation.create!(
        role: other.default_user_role,
        resource: other,
        inviter: seller_user,
        email: 'elsewhere@example.com'
      )

      get :index, as: :json

      expect(json_response['data'].pluck('email')).not_to include('elsewhere@example.com')
    end
  end

  describe 'PATCH #resend' do
    it 'sends the offer again' do
      patch :resend, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end

    it 'refuses once the offer has lapsed' do
      invitation.update_column(:expires_at, 1.day.ago)

      patch :resend, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_expired'))
    end

    it 'says the offer was accepted rather than 404ing on it' do
      invitation.update_columns(status: 'accepted', accepted_at: Time.current)

      patch :resend, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_already_accepted'))
    end

    # Loaded as pending, then accepted or revoked by another request before
    # the resend took its lock.
    it 'says the offer was accepted when it was accepted in the meantime' do
      allow_any_instance_of(Spree::Invitation).to receive(:accepted?).and_return(true)

      patch :resend, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_already_accepted'))
    end

    it 'says the offer was revoked when it was revoked in the meantime' do
      allow_any_instance_of(Spree::Invitation).to receive(:deleted?).and_return(true)

      patch :resend, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_revoked'))
    end

    it "404s on another seller's invitation" do
      other = spree_sellers(:northwind)
      theirs = Spree::Invitation.create!(
        role: other.default_user_role,
        email: 'invitee3@example.com',
        resource: other,
        inviter: seller_user
      )

      patch :resend, params: { id: theirs.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE #destroy' do
    it 'withdraws the offer' do
      delete :destroy, params: { id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(seller.reload.invitations.pending).to be_empty
    end

    it "404s on another seller's invitation" do
      other = spree_sellers(:northwind)
      theirs = Spree::Invitation.create!(
        role: other.default_user_role,
        email: 'invitee4@example.com',
        resource: other,
        inviter: seller_user
      )

      delete :destroy, params: { id: theirs.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(theirs.reload).to be_present
    end
  end
end
