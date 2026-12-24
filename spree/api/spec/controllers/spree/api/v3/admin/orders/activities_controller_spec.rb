require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Orders::ActivitiesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:order) { spree_orders(:placed) }

  before { request.headers.merge!(headers) }

  def attach_avatar(user)
    user.avatar.attach(io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
                       filename: 'avatar.jpg', content_type: 'image/jpeg')
    user
  end

  describe 'GET #index' do
    before do
      Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil, created_at: 2.hours.ago)
      Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: admin_user,
        created_at: 1.hour.ago
      )
    end

    it 'lists the order’s entries newest first' do
      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('kind')).to eq(%w[comment order.placed])
      expect(json_response['data'].first).to include('subject_type' => 'order', 'subject_id' => order.prefixed_id)
    end

    it 'sorts as the caller asks' do
      get :index, params: { order_id: order.prefixed_id, sort: 'created_at' }, as: :json

      expect(json_response['data'].pluck('kind')).to eq(%w[order.placed comment])
    end

    context 'with a key that may read orders but not payments or refunds' do
      let(:secret_api_key) do
        Spree::ApiKey.create!(
          name: 'API key 1',
          server_side: false,
          key_type: 'secret',
          store: store,
          scopes: %w[read_orders]
        )
      end
      let(:headers) { api_key_headers }

      it 'shows the amount but not what identifies the payment' do
        Spree::Activity.create!(
          subject: order,
          kind: 'payment.completed',
          category: 'payments',
          body: nil,
          details: { 'amount' => '10.00', 'brand' => 'visa', 'last4' => '4242', 'transaction_id' => 'ch_1' }
        )

        get :index, params: { order_id: order.prefixed_id, q: { category_eq: 'payments' } }, as: :json

        expect(json_response['data'].sole['details']).to eq('amount' => '10.00')
      end
    end

    it 'filters by category' do
      get :index, params: { order_id: order.prefixed_id, q: { category_eq: 'comments' } }, as: :json

      expect(json_response['data'].pluck('kind')).to eq(%w[comment])
    end

    it 'expands the order change an entry records' do
      change = Spree::OrderChanges::Apply.call(order: order, actions: [{ kind: 'update_item', line_item: order.line_items.first, quantity: 2 }]).value
      Spree::Activity.create!(
        subject: order,
        kind: 'order_change.confirmed',
        category: 'changes',
        body: nil,
        order_change: change
      )

      get :index, params: { order_id: order.prefixed_id, expand: 'order_change.actions.variant' }, as: :json

      entry = json_response['data'].find { |activity| activity['kind'] == 'order_change.confirmed' }
      expect(entry['order_change']['actions'].sole['variant']['id']).to eq(order.line_items.first.variant.prefixed_id)
    end

    it 'never lists another order’s entries' do
      other = spree_orders(:other_placed)
      Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: other
      )

      get :index, params: { order_id: order.prefixed_id }, as: :json

      expect(json_response['data'].length).to eq(2)
    end

    it 'shows each author with their picture' do
      attach_avatar(admin_user)

      get :index, params: { order_id: order.prefixed_id, expand: 'actor' }, as: :json

      comment = json_response['data'].find { |entry| entry['kind'] == 'comment' }
      expect(comment['actor']['avatar_url']).to be_present
    end

    it_behaves_like 'a list without N+1 queries' do
      before do
        attach_avatar(admin_user)
        Spree::Activity.create!(
          kind: 'comment',
          category: 'comments',
          body: 'Customer asked to hold the parcel until Monday.',
          subject: order,
          actor: attach_avatar(spree_admin_users(:admin))
        )
      end

      subject { get :index, params: { order_id: order.prefixed_id, expand: 'actor,order_change.actions.variant' }, as: :json }
    end
  end

  describe 'POST #create' do
    it 'adds a comment by the signed-in staff member' do
      post :create, params: { order_id: order.prefixed_id, body: 'Call before delivery' }, as: :json

      expect(response).to have_http_status(:created)
      comment = order.activities.sole
      expect([comment.kind, comment.body, comment.actor]).to eq(['comment', 'Call before delivery', admin_user])
    end

    context 'with an API key' do
      let(:headers) { api_key_headers }

      it 'records the key as the author' do
        post :create, params: { order_id: order.prefixed_id, body: 'Synced from the ERP' }, as: :json

        expect(order.activities.sole.actor).to eq(secret_api_key)
      end
    end

    it 'refuses an empty comment' do
      post :create, params: { order_id: order.prefixed_id, body: ' ' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'cannot comment on another store’s order' do
      other = Spree::Order.create!(email: 'buyer@example.com', store: spree_stores(:other), status: 'placed', completed_at: Time.current)

      post :create, params: { order_id: other.prefixed_id, body: 'Hello' }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH #update' do
    it 'rewrites a comment its author wrote and marks it edited' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: admin_user
      )

      patch :update, params: { order_id: order.prefixed_id, id: comment.prefixed_id, body: 'Hold until Monday' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['body']).to eq('Hold until Monday')
      expect(json_response['edited_at']).to be_present
    end

    it 'refuses someone else’s comment' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: spree_admin_users(:admin)
      )

      patch :update, params: { order_id: order.prefixed_id, id: comment.prefixed_id, body: 'Mine now' }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(comment.reload.body).not_to eq('Mine now')
    end

    it 'refuses a comment posted more than five minutes ago' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: admin_user,
        created_at: 6.minutes.ago
      )

      patch :update, params: { order_id: order.prefixed_id, id: comment.prefixed_id, body: 'Too late' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(comment.reload.body).not_to eq('Too late')
    end

    it 'refuses an empty comment' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: admin_user
      )

      patch :update, params: { order_id: order.prefixed_id, id: comment.prefixed_id, body: '' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'refuses an entry that is not a comment' do
      entry = Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil, actor: admin_user)

      patch :update, params: { order_id: order.prefixed_id, id: entry.prefixed_id, body: 'Rewritten' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(entry.reload.body).to be_nil
    end
  end

  describe 'DELETE #destroy' do
    it 'deletes a comment its author wrote' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: admin_user
      )

      delete :destroy, params: { order_id: order.prefixed_id, id: comment.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(order.activities.reload).to be_empty
    end

    it 'refuses someone else’s comment' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order,
        actor: spree_admin_users(:admin)
      )

      delete :destroy, params: { order_id: order.prefixed_id, id: comment.prefixed_id }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(comment.reload).to be_present
    end

    it 'refuses an entry that is not a comment' do
      entry = Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil, actor: admin_user)

      delete :destroy, params: { order_id: order.prefixed_id, id: entry.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(entry.reload).to be_present
    end
  end
end
