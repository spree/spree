require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Sellers::TeamController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:seller) { spree_sellers(:newcomer) }
  let(:member) { spree_admin_users(:admin) }

  before do
    request.headers.merge!(headers)
    seller.add_user(member)
  end

  describe 'GET #index' do
    it 'lists who runs the seller' do
      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].find { |member_row| member_row['id'] == member.prefixed_id }
      expect(row['email']).to eq(member.email)
    end

    # A seller belonging to another marketplace is not this operator's to read,
    # and reads as missing rather than as denied.
    it 'refuses a seller from another store' do
      other = Spree::Seller.create!(name: 'Seller 1', store: spree_stores(:other))

      get :index, params: { seller_id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #index without N+1 queries' do
    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { seller_id: seller.prefixed_id }, as: :json }

      let!(:others) do
        %w[packer shipper].map { |name| Spree.admin_user_class.create!(email: "#{name}@example.com", password: 'secret123') }.
          each { |user| seller.add_user(user) }
      end
    end
  end

  describe 'GET #index roles' do
    it 'lists a member with two roles once, with both' do
      packer = Spree::SellerRole.create!(store: store, name: 'Packer')
      seller.add_user(member, seller.roles.find_by!(seller_role: packer))

      get :index, params: { seller_id: seller.prefixed_id }, as: :json

      row = json_response['data'].select { |member_row| member_row['id'] == member.prefixed_id }.sole
      expect(row['roles'].pluck('name')).to contain_exactly('Owner', 'Packer')
    end
  end

  describe 'PATCH #update' do
    let!(:packer) { Spree::SellerRole.create!(store: store, name: 'Packer') }
    let(:packer_role) { seller.roles.find_by!(seller_role: packer) }

    it "replaces the member's roles and withdraws their other invitations here" do
      seller.add_user(Spree.admin_user_class.create!(email: 'co-owner@example.com', password: 'secret123'))
      # Sent before they joined, so it skips the check that refuses members.
      pending_invite = Spree::Invitation.new(
        resource: seller, role: seller.default_user_role, email: member.email, invitee: member,
        inviter: spree_admin_users(:other_admin)
      )
      pending_invite.save!(validate: false)

      patch :update, params: { seller_id: seller.prefixed_id, id: member.prefixed_id, role_ids: [packer_role.prefixed_id] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['roles'].pluck('name')).to eq(['Packer'])
      expect(member.spree_roles.for_resource(seller)).to eq([packer_role])
      expect(Spree::Invitation.exists?(pending_invite.id)).to be(false)
    end

    # An assignment does not check who owns the role: an unscoped lookup
    # would make the seller's member a store admin.
    it "answers 404 for a store role's id" do
      store_admin_role = Spree::Role.default_admin_role(store)

      expect do
        patch :update, params: { seller_id: seller.prefixed_id, id: member.prefixed_id, role_ids: [store_admin_role.prefixed_id] }, as: :json
      end.not_to(change { member.role_users.pluck(:role_id).sort })

      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 for another seller's role" do
      other_role = Spree::Role.default_admin_role(Spree::Seller.create!(store: store, name: 'Lakeside Supply'))

      patch :update, params: { seller_id: seller.prefixed_id, id: member.prefixed_id, role_ids: [other_role.prefixed_id] }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'refuses an empty list' do
      patch :update, params: { seller_id: seller.prefixed_id, id: member.prefixed_id, role_ids: [] }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    # Only an owner can invite, so the team could not grow again without staff.
    it "refuses to take the owner role from the seller's last owner" do
      owners = Spree::RoleUser.where(role: seller.roles.select(&:owner?)).where.not(user: member)
      owners.delete_all

      expect do
        patch :update, params: { seller_id: seller.prefixed_id, id: member.prefixed_id, role_ids: [packer_role.prefixed_id] }, as: :json
      end.not_to(change { member.role_users.pluck(:role_id).sort })

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to match(/at least one owner/)
    end
  end

  describe 'DELETE #destroy' do
    it 'revokes a member' do
      delete :destroy, params: { seller_id: seller.prefixed_id, id: member.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(seller.reload.users).not_to include(member)
    end

    it 'refuses a member of another seller' do
      stranger = spree_admin_users(:other_admin)
      spree_sellers(:other_newcomer).add_user(stranger)

      delete :destroy, params: { seller_id: seller.prefixed_id, id: stranger.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end
end
