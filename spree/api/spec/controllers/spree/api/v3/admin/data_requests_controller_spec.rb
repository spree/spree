require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::DataRequestsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { spree_customers(:jane) }

  before { request.headers.merge!(headers) }

  describe 'POST #create' do
    subject { post :create, params: { customer_id: customer.prefixed_id, kind: 'access' }, as: :json }

    it 'records the request' do
      expect { subject }.to change(Spree::DataRequest, :count).by(1)
      expect(response).to have_http_status(:accepted)
    end

    it 'refuses a customer the principal is not allowed to see' do
      restricted = Spree::Ability.new(admin_user)
      restricted.cannot :show, Spree.customer_class, id: customer.id
      allow_any_instance_of(described_class).to receive(:current_ability).and_return(restricted)

      expect { subject }.not_to change(Spree::DataRequest, :count)
      expect(response).to have_http_status(:not_found)
    end
  end
end
