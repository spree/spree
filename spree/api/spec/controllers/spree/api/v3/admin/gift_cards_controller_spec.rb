require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::GiftCardsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:gift_card) { Spree::GiftCard.create!(store: store, amount: 50, currency: 'USD') }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it 'returns gift cards in the current store' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |g| g['id'] }).to include(gift_card.prefixed_id)
    end

    # A filter or a sort answers a question about the records it reaches, so
    # it needs the permission an expand of those records needs.
    context 'with a key that reads gift cards but not orders or customers' do
      let(:gift_card_key) { create_api_key(name: 'API key 2', store: store, scopes: ['read_gift_cards']) }
      let(:headers) { { 'x-spree-api-key' => gift_card_key.plaintext_token } }

      before { spree_orders(:placed).update_columns(gift_card_id: gift_card.id, email: 'secret@example.com') }

      it 'ignores filters and sorts that reach them, under any association name', :aggregate_failures do
        [{ q: { orders_email_start: 'zzz' } }, { q: { orders_total_gteq: 1_000_000 } },
         { q: { customers_email_start: 'zzz' } }, { q: { users_email_start: 'zzz' } },
         { sort: 'orders_email' }].each do |params|
          get :index, params: params, as: :json

          expect(json_response['data'].map { |card| card['id'] }).to eq([gift_card.prefixed_id]), params.inspect
        end
      end

      it 'still filters on the gift cards themselves' do
        get :index, params: { q: { code_eq: 'NOSUCHCODE' } }, as: :json

        expect(json_response['data']).to be_empty
      end
    end

    it 'filters through orders for a caller who may read them' do
      spree_orders(:placed).update_columns(gift_card_id: gift_card.id, email: 'buyer@example.com')

      get :index, params: { q: { orders_email_start: 'zzz' } }, as: :json

      expect(json_response['data']).to be_empty
    end

    # The issuer is an admin user, whose sessions and inviter are staff data.
    context 'when expanding the issuer\'s staff data without staff permission' do
      let(:gift_cards_role) do
        Spree::Role.create!(
          resource: @default_store,
          name: 'gift_cards_only',
          permissions: %w[read_gift_cards]
        )
      end
      let(:caller) do
        Spree.admin_user_class.create!(email: 'staffer@example.com', password: 'secret123').tap do |u|
          Spree::RoleUser.create!(
            user: u,
            role: gift_cards_role
          )
        end
      end
      let(:headers) do
        api_key_headers.merge('Authorization' => "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(caller, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_ADMIN)}")
      end

      before do
        gift_card.update!(created_by: admin_user)
        Spree::RefreshToken.create!(user: admin_user, audience: 'admin_api', expires_at: Spree::RefreshToken.default_expiry.from_now,
                                    ip_address: '203.0.113.7')
      end

      it 'leaves the sessions out' do
        get :index, params: { expand: 'created_by.sessions' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include('203.0.113.7')
      end

      it 'leaves the inviter out' do
        inviter = Spree.admin_user_class.create!(
          email: 'admin1@example.com',
          password: 'secret123',
          first_name: 'Ada',
          last_name: 'Inviter'
        ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
        Spree::Invitation.create!(
          role: Spree::Role.create!(name: 'Role 2', resource: @default_store),
          email: 'invitee1@example.com',
          resource: store,
          inviter: inviter
        ).
          update_columns(invitee_type: admin_user.class.polymorphic_name, invitee_id: admin_user.id, status: 'accepted')

        get :index, params: { expand: 'created_by.inviter' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include(inviter.prefixed_id)
      end

      it 'names the issuer without their roles or stores' do
        get :index, params: { expand: 'created_by' }, as: :json

        issuer = json_response['data'].find { |card| card['id'] == gift_card.prefixed_id }['created_by']
        expect(issuer).to include('email' => admin_user.email, 'roles' => [], 'stores' => [])
      end
    end

    it 'excludes gift cards from other stores' do
      other_store = spree_stores(:other)
      other_card = Spree::GiftCard.create!(store: other_store, amount: 25, currency: 'USD')

      subject
      ids = json_response['data'].map { |g| g['id'] }
      expect(ids).to include(gift_card.prefixed_id)
      expect(ids).not_to include(other_card.prefixed_id)
    end

    it 'surfaces the amount as a decimal string and ISO timestamps' do
      subject
      entry = json_response['data'].find { |g| g['id'] == gift_card.prefixed_id }
      expect(entry['amount']).to eq('50.00')
      expect(entry['currency']).to eq('USD')
      expect(entry['created_at']).to match(/\A\d{4}-\d{2}-\d{2}T/)
    end

    it 'does not embed customer or created_by by default' do
      gift_card.update!(customer: create_customer(email: 'vip@example.com'))

      subject
      entry = json_response['data'].find { |g| g['id'] == gift_card.prefixed_id }
      expect(entry).not_to have_key('customer')
      expect(entry).not_to have_key('created_by')
      expect(entry).not_to have_key('gift_card_batch')
    end

    it 'exposes flat prefixed-ID references even without expand' do
      customer = spree_customers(:jane)
      admin = spree_admin_users(:admin)
      gift_card.update!(customer: customer, created_by: admin)

      subject
      entry = json_response['data'].find { |g| g['id'] == gift_card.prefixed_id }
      expect(entry['customer_id']).to eq(customer.prefixed_id)
      expect(entry['created_by_id']).to eq(admin.prefixed_id)
    end

    it 'embeds customer + created_by when expand=customer,created_by is passed' do
      customer = create_customer(email: 'vip@example.com')
      admin = Spree.admin_user_class.create!(
        password: 'secret123',
        first_name: 'Ada',
        last_name: 'Admin',
        email: 'ada@example.com'
      ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
      gift_card.update!(customer: customer, created_by: admin)

      get :index, params: { expand: 'customer,created_by' }, as: :json
      entry = json_response['data'].find { |g| g['id'] == gift_card.prefixed_id }
      expect(entry['customer']['id']).to eq(customer.prefixed_id)
      expect(entry['customer']['email']).to eq('vip@example.com')
      expect(entry['created_by']['email']).to eq('ada@example.com')
      expect(entry['created_by']['stores'].pluck('id')).to eq([store.prefixed_id])
    end
  end

  describe 'GET #show' do
    subject { get :show, params: { id: gift_card.prefixed_id }, as: :json }

    it 'returns the gift card' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(gift_card.prefixed_id)
      expect(json_response['code']).to eq(gift_card.display_code)
      expect(json_response['status']).to eq('active')
    end

    it 'returns 404 for a gift card from another store' do
      other_card = Spree::GiftCard.create!(amount: 10, store: spree_stores(:other))

      get :show, params: { id: other_card.prefixed_id }, as: :json
      expect(response).to have_http_status(:not_found)
    end

    it 'reports expired status when the card is past its expiration' do
      expired = Spree::GiftCard.create!(expires_at: 1.day.ago, store: store, amount: 5, currency: 'USD')
      get :show, params: { id: expired.prefixed_id }, as: :json
      expect(json_response['status']).to eq('expired')
      expect(json_response['expired']).to be(true)
      expect(json_response['active']).to be(false)
    end
  end

  describe 'POST #create' do
    let(:create_params) { { amount: '25.00', currency: 'USD', expires_at: '2030-12-31' } }

    it 'creates a gift card scoped to the current store and stamps created_by' do
      expect { post :create, params: create_params, as: :json }.to change(Spree::GiftCard, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['amount']).to eq('25.00')
      expect(json_response['currency']).to eq('USD')
      created = Spree::GiftCard.last
      expect(created.store).to eq(store)
      # `created_by` is auto-stamped by Spree::Api::V3::ResourceController#build_resource.
      expect(created.created_by_id).to eq(admin_user.id)
    end

    # `created_by` on a gift card still points at admin users only — it
    # converts to a polymorphic actor in 6.1 — so a key-authenticated create
    # records nobody rather than raising on the type mismatch.
    context 'when a secret API key made the call' do
      let(:headers) { api_key_headers }

      it 'creates the gift card without an actor' do
        expect { post :create, params: create_params, as: :json }.to change(Spree::GiftCard, :count).by(1)

        expect(response).to have_http_status(:created)
        expect(Spree::GiftCard.last.created_by_id).to be_nil
      end
    end

    it 'attaches a customer when customer_id is passed as a prefixed ID' do
      customer = create_customer(email: 'buyer@example.com')

      post :create, params: create_params.merge(customer_id: customer.prefixed_id, expand: 'customer'), as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['customer']['id']).to eq(customer.prefixed_id)
      expect(json_response['customer']['email']).to eq('buyer@example.com')
    end

    # The id is resolved through the caller's ability, never looked up raw
    # across every customer.
    it 'refuses a raw integer customer id' do
      customer = spree_customers(:jane)

      post :create, params: create_params.merge(customer_id: customer.id), as: :json

      expect(response).to have_http_status(:not_found)
    end

    # Attaching a customer embeds their record in the response, so a key
    # cleared only for gift cards must not be able to read customers this way.
    context 'with a key that holds gift cards but not customers' do
      let(:gift_card_key) { create_api_key(name: 'API key 1', store: store, scopes: ['write_gift_cards']) }
      let(:headers) { { 'x-spree-api-key' => gift_card_key.plaintext_token } }

      it 'refuses to attach a customer' do
        customer = create_customer(email: 'secret@example.com')

        expect {
          post :create, params: create_params.merge(customer_id: customer.prefixed_id, expand: 'customer'), as: :json
        }.not_to change(Spree::GiftCard, :count)

        expect(response).to have_http_status(:forbidden)
        expect(response.body).not_to include('secret@example.com')
      end

      it 'does not embed the customer through expand' do
        gift_card.update!(customer: create_customer(email: 'secret@example.com'))

        get :show, params: { id: gift_card.prefixed_id, expand: 'customer' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response).not_to have_key('customer')
      end
    end

    it 'returns 422 when amount is missing' do
      post :create, params: { currency: 'USD' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('validation_error')
      expect(json_response['error']['details']).to have_key('amount')
    end

    it 'returns 422 when amount is not positive' do
      post :create, params: { amount: '0', currency: 'USD' }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'auto-generates a code when not provided' do
      post :create, params: create_params, as: :json
      expect(response).to have_http_status(:created)
      expect(json_response['code']).to match(/\A[A-Z0-9]+\z/)
    end

    it 'honors a caller-supplied code' do
      post :create, params: create_params.merge(code: 'WELCOME50'), as: :json
      expect(response).to have_http_status(:created)
      expect(json_response['code']).to eq('WELCOME50')
    end
  end

  describe 'PATCH #update' do
    it 'updates editable attributes on an active card' do
      patch :update, params: { id: gift_card.prefixed_id, amount: '75.00' }, as: :json
      expect(response).to have_http_status(:ok)
      expect(json_response['amount']).to eq('75.00')
    end

    it 'returns 404 for a card from another store' do
      other_card = Spree::GiftCard.create!(amount: 10, store: spree_stores(:other))
      patch :update, params: { id: other_card.prefixed_id, amount: '5.00' }, as: :json
      expect(response).to have_http_status(:not_found)
    end

    context 'when the card has been used' do
      let!(:redeemed_card) { Spree::GiftCard.create!(store: store, amount: 44, currency: 'USD') }
      let!(:partly_used_card) { Spree::GiftCard.create!(store: store, amount: 100, currency: 'USD') }

      before do
        redeemed_card.update_columns(amount_used: 44, status: 'redeemed')
        partly_used_card.update_columns(amount_used: 44, status: 'partially_redeemed')
      end

      it 'refuses to change the amount and leaves the balance alone' do
        patch :update, params: { id: redeemed_card.prefixed_id, amount: '100.00' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details']).to have_key('amount')
        redeemed_card.reload
        expect(redeemed_card.amount).to eq(44)
        expect(redeemed_card.amount_remaining).to eq(0)
      end

      it 'refuses to change the currency and amount and leaves the balance alone' do
        patch :update, params: { id: partly_used_card.prefixed_id, amount: '40.00', currency: 'EUR' }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['details'].keys).to include('amount', 'currency')
        partly_used_card.reload
        expect(partly_used_card.amount).to eq(100)
        expect(partly_used_card.currency).to eq('USD')
        expect(partly_used_card.amount_remaining).to eq(56)
      end

      it 'still updates other attributes when the amount is sent unchanged' do
        patch :update, params: { id: partly_used_card.prefixed_id, amount: '100.00', expires_at: '2030-12-31' }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['expires_at']).to eq('2030-12-31')
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes an unused gift card' do
      expect { delete :destroy, params: { id: gift_card.prefixed_id }, as: :json }
        .to change(Spree::GiftCard, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end

    it 'refuses to delete a redeemed gift card' do
      redeemed = Spree::GiftCard.create!(
        store: store, amount: 10, amount_used: 10, currency: 'USD', status: :redeemed, redeemed_at: Time.current
      )
      delete :destroy, params: { id: redeemed.prefixed_id }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::GiftCard.exists?(redeemed.id)).to be(true)
    end

    # V-3836: deleting a card that an open cart or draft order holds takes it
    # off that record first, so no store credit or payment from it survives.
    context 'when a draft order holds the card' do
      let!(:held_card) { Spree::GiftCard.create!(store: store, amount: 30, currency: 'USD') }
      let!(:draft) { spree_orders(:unpacked) }

      before do
        draft.line_items.first.update_columns(price: 20)
        draft.update_columns(item_total: 20, total: 20)
        expect(Spree.gift_card_apply_workflow.call(gift_card: held_card, order: draft)).to be_success
        expect(draft.reload.payments.store_credits.checkout.sum(:amount)).to eq(20)
      end

      it 'takes the card off the draft and deletes it' do
        expect { delete :destroy, params: { id: held_card.prefixed_id }, as: :json }.
          to change(Spree::GiftCard, :count).by(-1)

        expect(response).to have_http_status(:no_content)
        draft.reload
        expect(draft.gift_card_id).to be_nil
        expect(draft.payments.store_credits.checkout).to be_empty
        expect(Spree::StoreCredit.where(originator_type: 'Spree::GiftCard', originator_id: held_card.id)).to be_empty
      end
    end

    context 'when an abandoned guest cart holds the card' do
      let!(:held_card) { Spree::GiftCard.create!(store: store, amount: 60, currency: 'USD') }
      let!(:cart) { spree_carts(:filled) }

      before do
        cart.line_items.first.update_columns(price: 60)
        cart.update_columns(item_total: 60, total: 60)
        expect(Spree.gift_card_apply_workflow.call(gift_card: held_card, order: cart)).to be_success
      end

      it 'releases the cart and deletes the card' do
        delete :destroy, params: { id: held_card.prefixed_id }, as: :json

        expect(response).to have_http_status(:no_content)
        expect(Spree::GiftCard.exists?(held_card.id)).to be(false)
        expect(cart.reload.gift_card_id).to be_nil
        expect(cart.payments.store_credits.checkout).to be_empty
      end

      context 'while the cart is being completed' do
        before { cart.update_column(:completing_at, Time.current) }

        it 'refuses the delete and leaves the cart holding the card' do
          delete :destroy, params: { id: held_card.prefixed_id }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(Spree::GiftCard.exists?(held_card.id)).to be(true)
          expect(cart.reload.gift_card_id).to eq(held_card.id)
          expect(cart.payments.store_credits.checkout.sum(:amount)).to eq(60)
        end
      end
    end
  end
end
