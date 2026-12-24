require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::CustomersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:customer) { spree_customers(:jane) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'returns customers' do
      get :index, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |c| c['id'] }).to include(customer.prefixed_id)
    end

    context 'with ransack search' do
      let!(:matching) { spree_customers(:jane) }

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
      let!(:parent) { Spree::Company.create!(store: store, name: 'Acme Corp') }
      let!(:division) { Spree::Company.create!(store: store, name: 'EMEA', parent: parent, kind: 'division') }
      let!(:group_buyer) { spree_customers(:sam) }
      let!(:division_buyer) { spree_customers(:ana) }

      before do
        Spree::CompanyMembership.create!(company: parent, customer: group_buyer)
        Spree::CompanyMembership.create!(company: division, customer: division_buyer)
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
        other = Spree::Company.create!(store: spree_stores(:other), name: 'Other Tenant')
        Spree::CompanyMembership.create!(
          company: other,
          customer: Spree.customer_class.create!(email: 'customer2@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                                 store: other.store)
        )

        get :index, params: { q: { with_standing_for_company: other.prefixed_id } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data']).to be_empty
      end
    end
  end

  # Customers belong to a store: another store's are neither listed nor found.
  describe "another store's customer" do
    let!(:other) do
      Spree.customer_class.create!(
        email: 'customer3@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: spree_stores(:other)
      )
    end

    it 'is not listed' do
      get :index, as: :json

      expect(json_response['data'].pluck('id')).to include(customer.prefixed_id)
      expect(json_response['data'].pluck('id')).not_to include(other.prefixed_id)
    end

    it 'is not found' do
      get :show, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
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
      let(:customers_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: ['read_customers']
        )
      end
      let(:headers) { { 'x-spree-api-key' => customers_key.plaintext_token } }

      it 'drops expansions into orders and store credits' do
        spree_orders(:placed).tap { |order| order.update!(customer: customer) }

        get :show, params: { id: customer.prefixed_id, expand: 'orders.payments,store_credits' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).not_to have_key('orders')
        expect(json_response).not_to have_key('store_credits')
      end
    end

    describe 'saved payment methods' do
      let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store) }
      let!(:card) do
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: customer,
          payment_method: payment_method
        )
      end
      let!(:source) do
        Spree::PaymentSource.create!(
          customer: customer,
          payment_method: payment_method,
          gateway_payment_profile_id: 'src_1'
        )
      end

      before do
        other_store_method = Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: spree_stores(:other))
        Spree::CreditCard.create!(
          name: 'Spree Commerce',
          number: '4111111111111111',
          month: 12,
          year: 1.year.from_now.year,
          verification_value: 123,
          cc_type: 'visa',
          customer: customer,
          payment_method: other_store_method
        )
        Spree::PaymentSource.create!(customer: customer, payment_method: other_store_method, gateway_payment_profile_id: 'src_2')
      end

      it "expands the customer's cards and sources saved in this store, with their payment method" do
        get :show, params: { id: customer.prefixed_id,
                             expand: 'credit_cards,credit_cards.payment_method,payment_sources,payment_sources.payment_method' }, as: :json

        expect(json_response['credit_cards'].pluck('id')).to eq([card.prefixed_id])
        expect(json_response['payment_sources'].pluck('id')).to eq([source.prefixed_id])
        expect(json_response['credit_cards'].first['payment_method']).to include('name' => payment_method.name)
      end

      context 'with a key that reads customers only' do
        let(:customers_key) do
          Spree::ApiKey.create!(
            name: 'API key 2',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: ['read_customers']
          )
        end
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
      spree_orders(:placed).tap { |order| order.update!(customer: customer) }

      get :show, params: { id: customer.prefixed_id, expand: 'orders' }, as: :json

      expect(json_response['orders']).to be_present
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

    # Whoever holds the account's email can reset its password, so a staff
    # change signs the customer out and announces the previous address.
    it 'signs the customer out and announces the change when staff change the email', events: true do
      Spree::RefreshToken.create!(audience: 'store_api', expires_at: Spree::RefreshToken.default_expiry.from_now, user: customer)
      previous_email = customer.email
      allow(Spree::Events).to receive(:publish).and_call_original

      patch :update, params: { id: customer.prefixed_id, email: 'new-address@example.com' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Spree::RefreshToken.where(user: customer)).to be_empty
      expect(Spree::Events).to have_received(:publish).
        with('customer.email_changed', anything, hash_including(previous_email: previous_email))
    end

    context 'with customer_group_ids' do
      let(:vip) { Spree::CustomerGroup.create!(store: store, name: 'VIPs') }
      let(:wholesale) { Spree::CustomerGroup.create!(store: store, name: 'Wholesale') }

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
      target = spree_customers(:sam)

      expect {
        delete :destroy, params: { id: target.prefixed_id }, as: :json
      }.to change(Spree.customer_class, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    context 'when customer has completed orders' do
      let(:target) { spree_customers(:sam) }
      before { spree_orders(:placed).tap { |order| order.update!(customer: target) } }

      it 'returns 422 with error' do
        delete :destroy, params: { id: target.prefixed_id }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe 'POST #bulk_add_to_groups' do
    let(:alice) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'alice@example.com'
      )
    end
    let(:bob) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'bob@example.com'
      )
    end
    let(:vip) { Spree::CustomerGroup.create!(store: store, name: 'VIPs') }
    let(:wholesale) { Spree::CustomerGroup.create!(store: store, name: 'Wholesale') }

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
      other_group = Spree::CustomerGroup.create!(name: 'Customer Group 5', store: spree_stores(:other))

      post :bulk_add_to_groups, params: {
        ids: [alice.prefixed_id], customer_group_ids: [other_group.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(other_group.reload.customers).to be_empty
      expect(json_response['customer_group_count']).to eq(0)
    end
  end

  describe 'POST #bulk_remove_from_groups' do
    let(:alice) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'alice@example.com'
      )
    end
    let(:bob) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'bob@example.com'
      )
    end
    let(:vip) { Spree::CustomerGroup.create!(store: store, name: 'VIPs') }

    before { vip.customers << [alice, bob] }

    it 'removes the listed customers from every listed group' do
      post :bulk_remove_from_groups, params: {
        ids: [alice.prefixed_id], customer_group_ids: [vip.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(vip.reload.customers).to eq([bob])
    end

    it 'is a no-op for non-members' do
      stranger = spree_customers(:sam)

      post :bulk_remove_from_groups, params: {
        ids: [stranger.prefixed_id], customer_group_ids: [vip.prefixed_id]
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(vip.reload.customers).to match_array([alice, bob])
    end
  end

  describe 'POST #bulk_add_tags' do
    let!(:alice) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'alice@example.com'
      ).tap { |u| store.add_user(u) }
    end
    let!(:bob) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'bob@example.com'
      ).tap { |u| store.add_user(u) }
    end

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
      expect(ActsAsTaggableOn::Tagging.where(taggable: alice, tag: ActsAsTaggableOn::Tag.find_by!(name: 'vip')).count).to eq(1)
    end

    it 'reuses an existing tag written in another letter case' do
      alice.tag_list.add('vip')
      alice.save!

      post :bulk_add_tags, params: {
        ids: [bob.prefixed_id], tags: ['VIP']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(bob.reload.tag_list).to eq(['vip'])
      expect(ActsAsTaggableOn::Tag.where('LOWER(name) = ?', 'vip').count).to eq(1)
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

    it 'refuses tags that are not tag names' do
      post :bulk_add_tags, params: {
        ids: [alice.prefixed_id], tags: [{ name: 'vip' }]
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'code')).to eq('parameter_invalid')
      expect(alice.reload.tag_list).to be_empty
    end

    it 'refuses tag names longer than a tag can hold' do
      post :bulk_add_tags, params: { ids: [alice.prefixed_id], tags: ['a' * 256] }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'code')).to eq('parameter_invalid')
    end

    it 'refuses a request without ids' do
      post :bulk_add_tags, params: { tags: ['vip'] }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'code')).to eq('missing_ids')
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
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'alice@example.com',
        tag_list: %w[vip newsletter]
      ).tap { |u| store.add_user(u) }
    end
    let!(:bob) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'bob@example.com',
        tag_list: ['vip']
      ).tap { |u| store.add_user(u) }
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
      stranger = spree_customers(:sam).tap { |u| store.add_user(u) }

      post :bulk_remove_tags, params: {
        ids: [stranger.prefixed_id], tags: ['vip']
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(stranger.reload.tag_list).to be_empty
    end
  end
end
