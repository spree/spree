require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Sellers::InvitationsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { spree_sellers(:newcomer) }
  let(:invitation) do
    Spree::Invitation.create!(
      email: 'invitee1@example.com',
      resource: seller,
      role: seller.default_user_role,
      inviter: admin_user
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists offers nobody has accepted' do
      invitation

      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |row| row['id'] }).to include(invitation.prefixed_id)
    end

    it 'does not expose the acceptance token' do
      invitation

      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      expect(response.body).not_to include(invitation.token)
    end

    # An accepted invitation is a team member, which the team endpoint lists.
    it 'leaves out one that has been accepted' do
      invitation.update!(accepted_at: Time.current, status: 'accepted')

      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      expect(json_response['data']).to be_empty
    end
  end

  describe 'POST #create' do
    let(:seller) { spree_sellers(:northwind) }

    it "adds someone to a trading seller's team without changing its status" do
      post :create, params: { seller_id: seller.prefixed_id, email: 'teammate@example.com' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['email']).to eq('teammate@example.com')
      expect(seller.invitations.last.role).to eq(seller.default_user_role)
      expect(seller.reload).to be_approved
    end

    it 'invites with one of the seller’s roles' do
      packer = Spree::SellerRole.create!(store: store, name: 'Packer')
      role = seller.roles.find_by!(seller_role: packer)

      post :create, params: { seller_id: seller.prefixed_id, email: 'packer@example.com', role_id: role.prefixed_id }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['role_name']).to eq('Packer')
    end

    it "answers 404 for a store role's id" do
      post :create, params: { seller_id: seller.prefixed_id, email: 'x@example.com', role_id: Spree::Role.default_admin_role(store).prefixed_id },
                    as: :json

      expect(response).to have_http_status(:not_found)
      expect(seller.invitations).to be_empty
    end

    it 'refuses a seller that was rejected' do
      seller.update!(status: 'rejected')

      post :create, params: { seller_id: seller.prefixed_id, email: 'teammate@example.com' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(seller.invitations).to be_empty
    end

    it 'refuses an address that is not an email' do
      post :create, params: { seller_id: seller.prefixed_id, email: 'nope' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(seller.invitations).to be_empty
    end
  end

  describe 'DELETE #destroy' do
    it 'withdraws the offer' do
      delete :destroy, params: { seller_id: seller.prefixed_id, id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Invitation.find_by(id: invitation.id)).to be_nil
    end

    it 'refuses an invitation belonging to another seller' do
      other = spree_sellers(:other_newcomer)
      stranger = Spree::Invitation.create!(
        email: 'invitee2@example.com',
        resource: other,
        role: other.default_user_role,
        inviter: admin_user
      )

      delete :destroy, params: { seller_id: seller.prefixed_id, id: stranger.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #resend' do
    # The mail is sent by a subscriber on the event, so the event is what this
    # endpoint is responsible for raising.
    it 'sends the offer again' do
      invitation # created before the expectation, so its own event is not caught
      expect_any_instance_of(Spree::Invitation).to receive(:publish_event).with('invitation.resent')

      patch :resend, params: { seller_id: seller.prefixed_id, id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
    end

    it 'refuses once the offer has lapsed' do
      invitation.update_column(:expires_at, 1.day.ago)

      patch :resend, params: { seller_id: seller.prefixed_id, id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_expired'))
    end

    it 'says the offer was accepted rather than 404ing on it' do
      invitation.update_columns(status: 'accepted', accepted_at: Time.current)

      patch :resend, params: { seller_id: seller.prefixed_id, id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_already_accepted'))
    end

    # Loaded as pending, then accepted or revoked by another request before
    # the resend took its lock.
    it 'says the offer was accepted when it was accepted in the meantime' do
      allow_any_instance_of(Spree::Invitation).to receive(:accepted?).and_return(true)

      patch :resend, params: { seller_id: seller.prefixed_id, id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_already_accepted'))
    end

    it 'says the offer was revoked when it was revoked in the meantime' do
      allow_any_instance_of(Spree::Invitation).to receive(:deleted?).and_return(true)

      patch :resend, params: { seller_id: seller.prefixed_id, id: invitation.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq(I18n.t('spree.invitation_revoked'))
    end
  end
end
