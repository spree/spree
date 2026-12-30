require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Companies::MembersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:role) { company.admin_role }
  let!(:own_membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: role) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the members with who they are and their role' do
      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      member = json_response['data'].sole
      expect(member['email']).to eq(user.email)
      expect(member['role_id']).to eq(company.admin_role.prefixed_id)
      expect(member['role']).to include('name' => 'admin')
    end

    it 'names each member, without repeating a query' do
      [%w[Ada Buyer], [nil, nil]].each_with_index do |(first_name, last_name), index|
        colleague = create_customer(email: "colleague#{index}@example.com", first_name: first_name, last_name: last_name)
        Spree::CompanyMembership.create!(company: company, customer: colleague)
      end

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(json_response['data'].pluck('email', 'full_name')).to contain_exactly(
        [user.email, user.full_name], ['colleague0@example.com', 'Ada Buyer'], ['colleague1@example.com', nil]
      )
    end

    it '404s a node without standing' do
      other = Spree::Company.create!(name: 'Acme Corp 2', store: store)

      get :index, params: { company_id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'as a Buyer' do
      let(:role) { company.buyer_role }

      it 'is forbidden' do
        get :index, params: { company_id: company.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'POST #create' do
    # A member typing an address cannot vouch that it is the person they
    # mean, so even an existing customer joins only by accepting the emailed
    # token — and the response does not reveal that the email has an account.
    it 'invites an existing customer rather than adding them' do
      buyer = create_customer(email: 'colleague@example.com')

      post :create, params: { company_id: company.prefixed_id, customer_email: 'colleague@example.com' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to start_with('cinv_')
      expect(company.memberships.reload.map(&:customer)).not_to include(buyer)
      expect(company.invitations.sole.email).to eq('colleague@example.com')
    end

    it 'invites an unknown email as a Buyer, recording the inviter' do
      post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com' }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to start_with('cinv_')
      expect(json_response).not_to have_key('token')
      expect(json_response['role_id']).to eq(company.buyer_role.prefixed_id)
      expect(company.invitations.sole.inviter).to eq(user)
    end

    it 'invites with the role asked for' do
      post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com', role_id: company.admin_role.prefixed_id },
                    as: :json

      expect(response).to have_http_status(:created)
      expect(company.invitations.sole.role).to eq(company.admin_role)
    end

    it "404s another company's role" do
      post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com',
                              role_id: Spree::Company.create!(
                                name: 'Acme Corp 3',
                                store: store
                              ).admin_role.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'refuses inviting a current member' do
      post :create, params: { company_id: company.prefixed_id, customer_email: user.email }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'lets a member of an ancestor act on a division' do
      division = Spree::Company.create!(name: 'Acme Corp 4', store: store, kind: 'division', parent: company)
      create_customer(email: 'colleague@example.com')

      post :create, params: { company_id: division.prefixed_id, customer_email: 'colleague@example.com' }, as: :json

      expect(response).to have_http_status(:created)
    end

    it 'asks a member who registered the company to confirm their email first' do
      stub_store_preferences(require_customer_email_confirmation: true)
      company.update!(registered_by: user)

      expect {
        post :create, params: { company_id: company.prefixed_id, customer_email: 'stranger@example.com' }, as: :json
      }.not_to change(Spree::CompanyInvitation, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('email_confirmation_required')
    end

    context 'as a Buyer' do
      let(:role) { company.buyer_role }

      it 'is forbidden' do
        post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com' }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(company.invitations).to be_empty
      end
    end

    context 'with a role that manages members but holds no other key' do
      let(:role) { company.roles.create!(name: 'member manager', permissions: %w[write_company_members]) }

      it 'cannot give a role holding keys it lacks' do
        post :create, params: { company_id: company.prefixed_id, customer_email: 'new@example.com', role_id: company.admin_role.prefixed_id },
                      as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end
  end

  describe 'PATCH #update' do
    let(:other) { Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company) }

    it 'changes the role' do
      patch :update, params: { company_id: company.prefixed_id, id: other.prefixed_id, role_id: company.admin_role.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['role_id']).to eq(company.admin_role.prefixed_id)
      expect(other.reload.role).to eq(company.admin_role)
    end

    it 'refuses demoting the last manager' do
      patch :update, params: { company_id: company.prefixed_id, id: own_membership.prefixed_id, role_id: company.buyer_role.prefixed_id },
                     as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(own_membership.reload.role).to eq(company.admin_role)
    end

    context 'as a Buyer' do
      let(:role) { company.buyer_role }

      it 'is forbidden' do
        patch :update, params: { company_id: company.prefixed_id, id: other.prefixed_id, role_id: company.admin_role.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with a role that manages members but holds no other key' do
      let(:role) { company.roles.create!(name: 'member manager', permissions: %w[write_company_members]) }

      it 'cannot change a member whose role holds keys it lacks' do
        admin = Spree::CompanyMembership.create!(company: company, customer: spree_customers(:jane), role: company.admin_role)

        patch :update, params: { company_id: company.prefixed_id, id: admin.prefixed_id, role_id: role.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
        expect(admin.reload.role).to eq(company.admin_role)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'lets a manager remove another member' do
      other = Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company)

      delete :destroy, params: { company_id: company.prefixed_id, id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::CompanyMembership.find_by(id: other.id)).to be_nil
    end

    it 'refuses the last manager leaving' do
      delete :destroy, params: { company_id: company.prefixed_id, id: own_membership.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::CompanyMembership.exists?(own_membership.id)).to be(true)
    end

    it 'lets a manager leave while another remains' do
      Spree::CompanyMembership.create!(company: company, customer: spree_customers(:jane), role: company.admin_role)

      delete :destroy, params: { company_id: company.prefixed_id, id: own_membership.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
    end

    it '404s a member of a node the caller has no standing over' do
      other_company = Spree::Company.create!(name: 'Acme Corp 5', store: store)
      other = Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: other_company)

      delete :destroy, params: { company_id: other_company.prefixed_id, id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'as a Buyer' do
      let(:role) { company.buyer_role }

      it 'cannot remove someone else' do
        other = Spree::CompanyMembership.create!(customer: spree_customers(:jane), company: company)

        delete :destroy, params: { company_id: company.prefixed_id, id: other.prefixed_id }, as: :json

        expect(response).to have_http_status(:forbidden)
      end

      it 'can always leave' do
        delete :destroy, params: { company_id: company.prefixed_id, id: own_membership.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
      end
    end
  end
end
