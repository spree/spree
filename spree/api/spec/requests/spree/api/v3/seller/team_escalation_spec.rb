require 'spec_helper'

# Nobody on a seller's team hands out more than they hold, and only an owner
# grants the owner role or acts on an owner. Roles are built here from the
# starter role table in docs/plans/6.2-seller-permissions.md.
RSpec.describe 'Seller team escalation', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }

  let(:owner_role) { seller.default_user_role }
  let(:manager_role) do
    Spree::Role.create!(
      name: 'Manager',
      resource: seller,
      permissions: %w[
        read_dashboard write_orders write_fulfillments write_products read_product_types write_media write_stock
        write_delivery_methods write_package_types write_seller_profile write_seller_team
      ]
    )
  end
  let(:catalog_role) do
    Spree::Role.create!(
      name: 'Catalog',
      resource: seller,
      permissions: %w[read_dashboard write_products read_product_types write_media write_stock read_package_types]
    )
  end
  let(:finance_role) do
    Spree::Role.create!(name: 'Finance', resource: seller, permissions: %w[read_dashboard read_orders read_seller_earnings])
  end

  let!(:owner) { member_with(owner_role) }
  let(:manager) { member_with(manager_role) }

  def member_with(role)
    Spree.admin_user_class.create!(email: "member-#{SecureRandom.hex(3)}@example.com", password: 'secret123').tap do |user|
      seller.add_user(user, role)
    end
  end

  def headers_for(user)
    {
      'Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(
        user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
      )}",
      'X-Spree-Seller-Id' => seller.prefixed_id
    }
  end

  def invitation_for(role)
    Spree::Invitation.create!(email: "invitee#{SecureRandom.hex(3)}@example.com", resource: seller, role: role, inviter: owner)
  end

  describe 'a Manager' do
    let(:headers) { headers_for(manager) }

    it 'cannot invite, because an invitation carries the owner role' do
      post '/api/v3/seller/team', params: { email: 'hire@example.com' }, headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(seller.invitations.find_by(email: 'hire@example.com')).to be_nil
    end

    it "cannot open an owner invitation's acceptance link" do
      invitation = invitation_for(owner_role)

      get "/api/v3/seller/invitations/#{invitation.prefixed_id}/acceptance_link", headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(response.body).not_to include(invitation.token)
    end

    it 'cannot resend an owner invitation' do
      invitation = invitation_for(owner_role)

      expect { patch "/api/v3/seller/invitations/#{invitation.prefixed_id}/resend", headers: headers }.
        not_to(change { invitation.reload.token })
      expect(response).to have_http_status(:forbidden)
    end

    it 'cannot grant a role holding a permission they lack' do
      invitation = invitation_for(finance_role)

      get "/api/v3/seller/invitations/#{invitation.prefixed_id}/acceptance_link", headers: headers
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body['error']['message']).to include('Finance')

      patch "/api/v3/seller/invitations/#{invitation.prefixed_id}/resend", headers: headers
      expect(response).to have_http_status(:forbidden)
    end

    it 'may grant a role within their own permissions' do
      invitation = invitation_for(catalog_role)

      get "/api/v3/seller/invitations/#{invitation.prefixed_id}/acceptance_link", headers: headers
      expect(response).to have_http_status(:ok)

      patch "/api/v3/seller/invitations/#{invitation.prefixed_id}/resend", headers: headers
      expect(response).to have_http_status(:ok)
    end

    it 'cannot remove an owner' do
      delete "/api/v3/seller/team/#{owner.prefixed_id}", headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(seller.users).to include(owner)
    end

    it 'cannot remove a member holding a permission they lack' do
      accountant = member_with(finance_role)

      delete "/api/v3/seller/team/#{accountant.prefixed_id}", headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(seller.users).to include(accountant)
    end

    it 'may remove a member within their own permissions' do
      cataloguer = member_with(catalog_role)

      delete "/api/v3/seller/team/#{cataloguer.prefixed_id}", headers: headers

      expect(response).to have_http_status(:no_content)
      expect(seller.users.reload).not_to include(cataloguer)
    end

    it 'cannot remove a member whose pending invitation they could not withdraw' do
      # Invited as an owner, then given another role before accepting.
      cataloguer = Spree.admin_user_class.create!(email: 'cataloguer@example.com', password: 'secret123')
      invitation = Spree::Invitation.create!(resource: seller, role: owner_role, inviter: owner, email: cataloguer.email)
      seller.add_user(cataloguer, catalog_role)

      delete "/api/v3/seller/team/#{cataloguer.prefixed_id}", headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(seller.users.reload).to include(cataloguer)
      expect(invitation.reload).to be_pending
    end

    it 'cannot withdraw an owner invitation, or one beyond their permissions' do
      [owner_role, finance_role].each do |role|
        invitation = invitation_for(role)

        delete "/api/v3/seller/invitations/#{invitation.prefixed_id}", headers: headers

        expect(response).to have_http_status(:forbidden)
        expect(Spree::Invitation.exists?(invitation.id)).to be(true)
      end
    end
  end

  describe 'an owner' do
    let(:headers) { headers_for(owner) }

    it 'may invite' do
      post '/api/v3/seller/team', params: { email: 'hire@example.com' }, headers: headers

      expect(response).to have_http_status(:created)
    end

    it 'may remove anyone, whatever their role holds' do
      accountant = member_with(finance_role)
      co_owner = member_with(owner_role)

      delete "/api/v3/seller/team/#{accountant.prefixed_id}", headers: headers
      expect(response).to have_http_status(:no_content)

      delete "/api/v3/seller/team/#{co_owner.prefixed_id}", headers: headers
      expect(response).to have_http_status(:no_content)
    end

    it 'may withdraw any invitation' do
      invitation = invitation_for(owner_role)

      delete "/api/v3/seller/invitations/#{invitation.prefixed_id}", headers: headers

      expect(response).to have_http_status(:no_content)
    end

    it 'cannot remove the last owner' do
      manager

      delete "/api/v3/seller/team/#{owner.prefixed_id}", headers: headers

      expect(response).to have_http_status(:forbidden)
      expect(seller.users).to include(owner)
    end
  end

  # A role made in Ruby before `seller_team` existed keeps team access through
  # its profile key, but no longer reaches the owner's invitations.
  describe 'a role saved with only the profile permission' do
    let(:profile_role) { Spree::Role.create!(name: 'Profile', resource: seller, permissions: %w[write_seller_profile]) }
    let(:headers) { headers_for(member_with(profile_role)) }

    it 'still reads the team' do
      get '/api/v3/seller/team', headers: headers

      expect(response).to have_http_status(:ok)
    end

    it "cannot open an owner invitation's acceptance link" do
      invitation = invitation_for(owner_role)

      get "/api/v3/seller/invitations/#{invitation.prefixed_id}/acceptance_link", headers: headers

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'a member without the team permission' do
    let(:headers) { headers_for(member_with(catalog_role)) }

    it 'cannot read the team or its invitations' do
      get '/api/v3/seller/team', headers: headers
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body['error']['details']).to eq('required_permission' => 'read_seller_team')

      get '/api/v3/seller/invitations', headers: headers
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'a member who may only read the team' do
    let(:reader_role) { Spree::Role.create!(name: 'Reader', resource: seller, permissions: %w[read_seller_team]) }

    # The link admits someone to the team, so reading it needs the write.
    it "cannot open an invitation's acceptance link" do
      invitation = invitation_for(catalog_role)

      get "/api/v3/seller/invitations/#{invitation.prefixed_id}/acceptance_link", headers: headers_for(member_with(reader_role))

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body['error']['details']).to eq('required_permission' => 'write_seller_team')
    end
  end

  # The request was let in with what the caller held when it arrived; the
  # change is judged by what they hold once the seller is locked.
  it 'refuses a Manager whose team permission was taken away while the request waited' do
    cataloguer = member_with(catalog_role)
    headers = headers_for(manager)
    allow_any_instance_of(Spree::Seller).to receive(:with_lock).and_wrap_original do |original, *args, &block|
      manager_role.update_column(:permissions, catalog_role.permissions)
      original.call(*args, &block)
    end

    delete "/api/v3/seller/team/#{cataloguer.prefixed_id}", headers: headers

    expect(response).to have_http_status(:forbidden)
    expect(seller.users).to include(cataloguer)
  end

  # A key the catalog no longer lets sellers hold grants nothing, so an
  # owner's role still carrying one must not lock the owner out of inviting.
  it 'lets an owner invite when the owner role stores a key sellers may no longer hold' do
    owner_role.update_column(:permissions, owner_role.permissions + %w[write_product_types])

    post '/api/v3/seller/team', params: { email: 'hire@example.com' }, headers: headers_for(owner)

    expect(response).to have_http_status(:created)
  end

  context 'with an ability class that has no catalog keys' do
    let(:plain_ability) do
      Class.new do
        include CanCan::Ability

        def initialize(_user, _options = {})
          can :manage, :all
        end
      end
    end

    before { allow(Spree).to receive(:ability_class).and_return(plain_ability) }

    it "judges the caller by their roles' keys" do
      post '/api/v3/seller/team', params: { email: 'hire@example.com' }, headers: headers_for(owner)
      expect(response).to have_http_status(:created)

      delete "/api/v3/seller/team/#{owner.prefixed_id}", headers: headers_for(manager)
      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses the team lists to a member without the team permission' do
      headers = headers_for(member_with(finance_role))

      get '/api/v3/seller/team', headers: headers
      expect(response).to have_http_status(:forbidden)

      get '/api/v3/seller/invitations', headers: headers
      expect(response).to have_http_status(:forbidden)
    end
  end

  # An invitation pointing at a role another seller owns is refused rather
  # than treated as granting nothing.
  it 'refuses an invitation whose role this seller does not own' do
    other_seller = spree_sellers(:lakeside)
    invitation = invitation_for(catalog_role)
    invitation.update_column(:role_id, Spree::Role.create!(name: 'Elsewhere', resource: other_seller).id)

    get "/api/v3/seller/invitations/#{invitation.prefixed_id}/acceptance_link", headers: headers_for(owner)

    expect(response).to have_http_status(:forbidden)
  end
end
