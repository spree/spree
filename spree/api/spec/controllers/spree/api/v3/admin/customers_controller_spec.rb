require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomersController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let!(:customer) { create(:user) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns customers' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |c| c['id'] }).to include(customer.prefixed_id)
    end

    context 'with ransack search' do
      let!(:matching) { create(:user, email: 'jane@example.com', first_name: 'Jane') }

      it 'filters by search scope' do
        get :index, params: { q: { search: 'jane' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |c| c['id'] }).to include(matching.prefixed_id)
      end

      it 'filters by email_cont' do
        get :index, params: { q: { email_cont: 'jane@example.com' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |c| c['id'] }).to contain_exactly(matching.prefixed_id)
      end
    end

    context 'filtering by company standing' do
      let!(:parent) { create(:company, store: store, name: 'Acme Corp') }
      let!(:division) { create(:company, store: store, name: 'EMEA', parent: parent, kind: 'division') }
      let!(:group_buyer) { create(:user) }
      let!(:division_buyer) { create(:user) }

      before do
        create(:company_membership, company: parent, customer: group_buyer)
        create(:company_membership, company: division, customer: division_buyer)
      end

      # Standing covers a node and its subtree, so the group-level buyer is a
      # legitimate purchaser for the division and must not be filtered out.
      it 'returns members of the node and of its ancestors' do
        get :index, params: { q: { with_standing_for_company: division.prefixed_id } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].map { |c| c['id'] }).
          to contain_exactly(group_buyer.prefixed_id, division_buyer.prefixed_id)
      end

      it 'returns nothing for a company belonging to another store' do
        other = create(:company, store: create(:store), name: 'Other Tenant')
        create(:company_membership, company: other, customer: create(:user))

        get :index, params: { q: { with_standing_for_company: other.prefixed_id } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data']).to be_empty
      end
    end
  end

  describe 'GET #show' do
    it 'returns the customer with computed stats' do
      get :show, params: { id: customer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(customer.prefixed_id)
      expect(json_response['email']).to eq(customer.email)
      expect(json_response).to have_key('orders_count')
      expect(json_response).to have_key('total_spent')
      expect(json_response).to have_key('tags')
    end

    it 'returns 404 for unknown id' do
      get :show, params: { id: 'cus_unknown' }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    # Orders and store credits have their own permissions; a role cleared for
    # customers alone must not read them through `?expand=`.
    context 'with a key that reads customers only' do
      let(:customers_key) { create(:api_key, :secret, store: store, scopes: ['read_customers']) }
      let(:headers) { { 'x-spree-api-key' => customers_key.plaintext_token } }

      it 'drops expansions into orders and store credits' do
        create(:completed_order_with_totals, store: store, customer: customer)

        get :show, params: { id: customer.prefixed_id, expand: 'orders.payments,store_credits' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).not_to have_key('orders')
        expect(json_response).not_to have_key('store_credits')
      end
    end

    describe 'saved payment methods' do
      let(:payment_method) { create(:credit_card_payment_method, store: store) }
      let!(:card) { create(:credit_card, customer: customer, payment_method: payment_method) }
      let!(:source) { create(:payment_source, customer: customer, payment_method: payment_method, gateway_payment_profile_id: 'src_1') }

      before do
        other_store_method = create(:credit_card_payment_method, store: create(:store))
        create(:credit_card, customer: customer, payment_method: other_store_method)
        create(:payment_source, customer: customer, payment_method: other_store_method, gateway_payment_profile_id: 'src_2')
      end

      it "expands the customer's cards and sources saved in this store, with their payment method" do
        get :show, params: { id: customer.prefixed_id,
                             expand: 'credit_cards,credit_cards.payment_method,payment_sources,payment_sources.payment_method' }, as: :json

        expect(json_response['credit_cards'].pluck('id')).to eq([card.prefixed_id])
        expect(json_response['payment_sources'].pluck('id')).to eq([source.prefixed_id])
        expect(json_response['credit_cards'].first['payment_method']).to include('name' => payment_method.name)
      end

      context 'with a key that reads customers only' do
        let(:customers_key) { create(:api_key, :secret, store: store, scopes: ['read_customers']) }
        let(:headers) { { 'x-spree-api-key' => customers_key.plaintext_token } }

        it 'expands the cards but not their payment method' do
          get :show, params: { id: customer.prefixed_id, expand: 'credit_cards,credit_cards.payment_method' }, as: :json

          card_json = json_response['credit_cards'].first
          expect(card_json['payment_method_id']).to eq(payment_method.prefixed_id)
          expect(card_json).not_to have_key('payment_method')
        end
      end
    end

    it 'expands orders for a caller who can read them' do
      create(:completed_order_with_totals, store: store, customer: customer)

      get :show, params: { id: customer.prefixed_id, expand: 'orders' }, as: :json

      expect(json_response['orders']).to be_present
    end
  end

  # Customers are global, but their orders, credits, groups and companies
  # belong to a store: the customer endpoints show this store's only, as the
  # nested credit card and payment source endpoints do.
  describe "another store's data" do
    let(:other_store) { create(:store) }
    let!(:order) { create(:completed_order_with_totals, store: store, customer: customer) }
    let!(:other_order) { create(:completed_order_with_totals, store: other_store, customer: customer) }
    let!(:credit) { create(:store_credit, store: store, customer: customer) }
    let!(:group) { create(:customer_group, store: store, customers: [customer]) }
    let!(:company) { create(:company, store: store) }
    let(:other_group) { create(:customer_group, store: other_store, customers: [customer]) }

    before do
      order.update_column(:total, 30)
      other_order.update_column(:total, 999)
      create(:store_credit, store: other_store, customer: customer)
      other_group
      create(:company_membership, company: company, customer: customer)
      create(:company_membership, company: create(:company, store: other_store), customer: customer)
    end

    it 'leaves them out of the order aggregates' do
      get :index, as: :json

      row = json_response['data'].find { |c| c['id'] == customer.prefixed_id }
      expect(row).to include('orders_count' => 1, 'total_spent' => '30.00')
    end

    # Companies are expanded on their own: orders and companies read their
    # external references with the same statement, which Prosopite would
    # take for one repeated query.
    it 'leaves them out of the expanded associations and group ids' do
      get :show, params: { id: customer.prefixed_id, expand: 'orders,store_credits,customer_groups' }, as: :json

      expect(json_response['orders'].pluck('id')).to eq([order.prefixed_id])
      expect(json_response['store_credits'].pluck('id')).to eq([credit.prefixed_id])
      expect(json_response['customer_groups'].pluck('id')).to eq([group.prefixed_id])
      expect(json_response['customer_group_ids']).to eq([group.prefixed_id])
      expect(json_response['orders_count']).to eq(1)

      get :show, params: { id: customer.prefixed_id, expand: 'companies' }, as: :json

      expect(json_response['companies'].pluck('id')).to eq([company.prefixed_id])
    end

    it 'does not match them in order filters' do
      get :index, params: { q: { orders_number_eq: other_order.number } }, as: :json
      expect(json_response['data']).to be_empty

      get :index, params: { q: { orders_number_eq: order.number } }, as: :json
      expect(json_response['data'].pluck('id')).to eq([customer.prefixed_id])
    end

    it 'does not match them in group filters' do
      get :index, params: { q: { customer_groups_id_in: [other_group.prefixed_id] } }, as: :json

      expect(json_response['data']).to be_empty
    end

    it 'does not count them towards the minimum spent' do
      get :index, params: { q: { with_min_total_spent: '100' } }, as: :json

      expect(json_response['data']).to be_empty
    end

    it_behaves_like 'a list without N+1 queries' do
      before { create(:completed_order_with_totals, store: store, customer: create(:user)) }

      subject { get :index, params: { expand: 'orders,store_credits,customer_groups' }, as: :json }
    end

    it_behaves_like 'a list without N+1 queries' do
      before { create(:company_membership, company: create(:company, store: store), customer: create(:user)) }

      subject { get :index, params: { expand: 'companies' }, as: :json }
    end
  end

  describe 'POST #create' do
    let(:create_params) do
      {
        email: 'new-customer@example.com',
        first_name: 'Sam',
        last_name: 'Johnson',
        phone: '+15555550199',
        accepts_email_marketing: true,
        tags: ['wholesale', 'priority']
      }
    end

    it 'creates a customer' do
      expect { post :create, params: create_params, as: :json }.to change(Spree.customer_class, :count).by(1)

      expect(response).to have_http_status(:created)
      created = Spree.customer_class.find_by_prefix_id(json_response['id'])
      expect(created.email).to eq('new-customer@example.com')
      expect(created.first_name).to eq('Sam')
      expect(created.tag_list).to contain_exactly('wholesale', 'priority')
    end

    context 'with invalid params' do
      it 'returns validation errors for missing email' do
        post :create, params: { first_name: 'NoEmail' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    # Admin-created customers don't pick a password upfront — the merchant
    # adds the profile and the customer claims the account via a separate
    # password-reset flow. The customer model uses `has_secure_password
    # validations: false`, so password presence is not enforced on create.
    # The Store API registration path enforces it separately (see store
    # customers_controller spec).
    context 'without password' do
      let(:no_password_params) { { email: 'no-password@example.com', first_name: 'Pat' } }

      it 'creates the customer' do
        expect { post :create, params: no_password_params, as: :json }.
          to change(Spree.customer_class, :count).by(1)

        expect(response).to have_http_status(:created)
      end

      it 'leaves the customer with no usable credential' do
        post :create, params: no_password_params, as: :json

        created = Spree.customer_class.find_by_prefix_id(json_response['id'])
        expect(created.password_digest).to be_blank
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates the customer' do
      patch :update, params: { id: customer.prefixed_id, first_name: 'Updated' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(customer.reload.first_name).to eq('Updated')
    end

    it 'replaces tags (not append)' do
      customer.update!(tag_list: ['old-tag'])

      patch :update, params: { id: customer.prefixed_id, tags: ['new-tag'] }, as: :json

      expect(response).to have_http_status(:ok)
      expect(customer.reload.tag_list).to contain_exactly('new-tag')
    end

    context 'with customer_group_ids' do
      let(:vip) { create(:customer_group, store: store, name: 'VIPs') }
      let(:wholesale) { create(:customer_group, store: store, name: 'Wholesale') }

      it 'replaces group membership using prefixed ids' do
        customer.customer_groups << vip

        patch :update, params: {
          id: customer.prefixed_id, customer_group_ids: [wholesale.prefixed_id]
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(customer.reload.customer_groups).to contain_exactly(wholesale)
        expect(json_response['customer_group_ids']).to contain_exactly(wholesale.prefixed_id)
      end

      it 'clears membership with an empty array' do
        customer.customer_groups << vip

        patch :update, params: { id: customer.prefixed_id, customer_group_ids: [] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(customer.reload.customer_groups).to be_empty
      end

      it "keeps the customer's groups in another store" do
        other_group = create(:customer_group, store: create(:store), customers: [customer])
        customer.customer_groups << vip

        patch :update, params: { id: customer.prefixed_id, customer_group_ids: [wholesale.prefixed_id] }, as: :json

        expect(response).to have_http_status(:ok)
        expect(customer.reload.customer_groups).to contain_exactly(wholesale, other_group)
        expect(json_response['customer_group_ids']).to contain_exactly(wholesale.prefixed_id)
      end
    end

    # PATCH without a password must not blank an existing credential.
    # has_secure_password only rewrites the digest when a non-blank password is
    # supplied, so this is the regression guard — a profile-only edit must not
    # accidentally invalidate the customer's ability to log in.
    context 'without password' do
      it 'updates profile fields without touching the existing credential' do
        original_digest = customer.password_digest
        expect(original_digest).to be_present

        patch :update, params: { id: customer.prefixed_id, first_name: 'Updated' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(customer.reload.first_name).to eq('Updated')
        expect(customer.password_digest).to eq(original_digest)
      end
    end

    # Staff never set an existing customer's password: that would let them
    # sign in to the storefront as the customer.
    context 'with a password' do
      it 'ignores it' do
        original_digest = customer.password_digest

        patch :update, params: { id: customer.prefixed_id, password: 'staff-chosen', password_confirmation: 'staff-chosen' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(customer.reload.password_digest).to eq(original_digest)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'destroys a customer with no orders' do
      target = create(:user)

      expect {
        delete :destroy, params: { id: target.prefixed_id }, as: :json
      }.to change(Spree.customer_class, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    context 'when customer has completed orders' do
      let(:target) { create(:user) }
      before { create(:completed_order_with_totals, customer: target, store: store) }

      it 'returns 422 with error' do
        delete :destroy, params: { id: target.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'POST #bulk_add_to_groups' do
    let(:alice) { create(:user, email: 'alice@example.com') }
    let(:bob) { create(:user, email: 'bob@example.com') }
    let(:vip) { create(:customer_group, store: store, name: 'VIPs') }
    let(:wholesale) { create(:customer_group, store: store, name: 'Wholesale') }

    it 'adds the listed customers to every listed group' do
      post :bulk_add_to_groups, params: {
        ids: [alice.prefixed_id, bob.prefixed_id],
        customer_group_ids: [vip.prefixed_id, wholesale.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(vip.reload.customers).to match_array([alice, bob])
      expect(wholesale.reload.customers).to match_array([alice, bob])
      expect(json_response).to eq('customer_count' => 2, 'customer_group_count' => 2)
    end

    it 'is idempotent — re-adding existing members is a no-op' do
      vip.customers << alice

      post :bulk_add_to_groups, params: {
        ids: [alice.prefixed_id], customer_group_ids: [vip.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(vip.reload.customers.size).to eq(1)
    end

    it 'ignores customer groups from other stores' do
      other_group = create(:customer_group, store: create(:store))

      post :bulk_add_to_groups, params: {
        ids: [alice.prefixed_id], customer_group_ids: [other_group.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(other_group.reload.customers).to be_empty
      expect(json_response['customer_group_count']).to eq(0)
    end
  end

  describe 'POST #bulk_remove_from_groups' do
    let(:alice) { create(:user, email: 'alice@example.com') }
    let(:bob) { create(:user, email: 'bob@example.com') }
    let(:vip) { create(:customer_group, store: store, name: 'VIPs') }

    before { vip.customers << [alice, bob] }

    it 'removes the listed customers from every listed group' do
      post :bulk_remove_from_groups, params: {
        ids: [alice.prefixed_id], customer_group_ids: [vip.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(vip.reload.customers).to eq([bob])
    end

    it 'is a no-op for non-members' do
      stranger = create(:user)

      post :bulk_remove_from_groups, params: {
        ids: [stranger.prefixed_id], customer_group_ids: [vip.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(vip.reload.customers).to match_array([alice, bob])
    end
  end

  describe 'POST #bulk_add_tags' do
    let!(:alice) { create(:user, email: 'alice@example.com').tap { |u| store.add_user(u) } }
    let!(:bob) { create(:user, email: 'bob@example.com').tap { |u| store.add_user(u) } }

    it 'adds the listed tags to every listed customer' do
      post :bulk_add_tags, params: {
        ids: [alice.prefixed_id, bob.prefixed_id],
        tags: %w[vip newsletter]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('customer_count' => 2, 'tag_count' => 2)
      expect(alice.reload.tag_list).to include('vip', 'newsletter')
      expect(bob.reload.tag_list).to include('vip', 'newsletter')
    end

    it 'is idempotent — re-adding the same tag does not duplicate it' do
      alice.tag_list.add('vip')
      alice.save!

      post :bulk_add_tags, params: {
        ids: [alice.prefixed_id], tags: ['vip']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(alice.reload.tag_list.count { |t| t == 'vip' }).to eq(1)
    end

    # Users aren't store-scoped (`Spree.customer_class.for_store` is a no-op by
    # design — admins are users too), so cross-store filtering happens at
    # the ability layer, not the relation. Bulk endpoints follow suit and
    # apply tags to any user the admin can update.
    it 'silently drops unreachable IDs' do
      post :bulk_add_tags, params: {
        ids: ['cus_nonexistent'], tags: ['vip']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['customer_count']).to eq(0)
    end

    it 'is a no-op when tags is empty' do
      post :bulk_add_tags, params: {
        ids: [alice.prefixed_id], tags: []
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('customer_count' => 1, 'tag_count' => 0)
      expect(alice.reload.tag_list).to be_empty
    end
  end

  describe 'POST #bulk_remove_tags' do
    let!(:alice) do
      create(:user, email: 'alice@example.com', tag_list: ['vip', 'newsletter']).tap { |u| store.add_user(u) }
    end
    let!(:bob) do
      create(:user, email: 'bob@example.com', tag_list: ['vip']).tap { |u| store.add_user(u) }
    end

    it 'removes the listed tags from every listed customer' do
      post :bulk_remove_tags, params: {
        ids: [alice.prefixed_id, bob.prefixed_id],
        tags: ['vip']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response).to eq('customer_count' => 2, 'tag_count' => 1)
      expect(alice.reload.tag_list).not_to include('vip')
      expect(alice.reload.tag_list).to include('newsletter')
      expect(bob.reload.tag_list).not_to include('vip')
    end

    it 'is a no-op for customers without the tag' do
      stranger = create(:user).tap { |u| store.add_user(u) }

      post :bulk_remove_tags, params: {
        ids: [stranger.prefixed_id], tags: ['vip']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stranger.reload.tag_list).to be_empty
    end
  end
end
