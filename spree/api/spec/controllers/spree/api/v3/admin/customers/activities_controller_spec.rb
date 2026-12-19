require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Customers::ActivitiesController, type: :controller do
  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { create(:user) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    before do
      create(:activity, subject: customer, kind: 'user.created', category: 'customer', body: nil, created_at: 2.hours.ago)
      create(:activity, subject: customer, actor: admin_user, created_at: 1.hour.ago)
    end

    it 'lists the customer’s entries newest first, naming the customer as their subject' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('kind')).to eq(%w[comment user.created])
      expect(json_response['data'].first).to include('subject_type' => 'customer', 'subject_id' => customer.prefixed_id)
    end

    it 'never lists an order’s entries' do
      create(:activity, subject: create(:completed_order_with_totals, store: store, customer: customer))

      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      expect(json_response['data'].length).to eq(2)
    end

    context 'with a role that can read customers but not orders' do
      include_context 'API v3 Admin with custom permissions'

      let(:custom_permissions) { %w[read_customers] }

      it 'reads the customer’s timeline' do
        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:ok)
      end

      it 'leaves out store credit and gift card entries, which have their own permissions' do
        create(:activity, subject: customer, kind: 'store_credit.created', category: 'store_credit', body: nil)
        create(:activity, subject: customer, kind: 'gift_card.created', category: 'gift_cards', body: nil)

        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(json_response['data'].pluck('kind')).to eq(%w[comment user.created])
      end

      context 'and store credits' do
        let(:custom_permissions) { %w[read_customers read_store_credits] }

        it 'lists the store credit entries but not the gift card ones' do
          create(:activity, subject: customer, kind: 'store_credit.created', category: 'store_credit', body: nil)
          create(:activity, subject: customer, kind: 'gift_card.created', category: 'gift_cards', body: nil)

          get :index, params: { customer_id: customer.prefixed_id }, as: :json

          expect(json_response['data'].pluck('kind')).to contain_exactly('comment', 'user.created', 'store_credit.created')
        end
      end
    end

    it_behaves_like 'a list without N+1 queries' do
      before { create(:activity, subject: customer, actor: create(:admin_user)) }

      subject { get :index, params: { customer_id: customer.prefixed_id, expand: 'actor' }, as: :json }
    end
  end

  describe 'POST #create' do
    it 'adds a comment by the signed-in staff member' do
      post :create, params: { customer_id: customer.prefixed_id, body: 'Prefers calls after 5pm' }, as: :json

      expect(response).to have_http_status(:created)
      comment = customer.activities.sole
      expect([comment.kind, comment.actor, comment.body]).to eq(['comment', admin_user, 'Prefers calls after 5pm'])
    end
  end

  describe 'PATCH #update' do
    it 'refuses someone else’s comment' do
      comment = create(:activity, subject: customer, actor: create(:admin_user))

      patch :update, params: { customer_id: customer.prefixed_id, id: comment.prefixed_id, body: 'Mine now' }, as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end
end
