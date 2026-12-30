require 'spec_helper'

{
  Spree::Api::V3::Store::ReturnReasonsController => 'Spree::ReturnReason',
  Spree::Api::V3::Store::ClaimReasonsController => 'Spree::ClaimReason'
}.each do |controller_class, reason_class|
  RSpec.describe controller_class, type: :controller do
    render_views

    include_context 'API v3 Store'

    before do
      request.headers['X-Spree-Api-Key'] = api_key.token
      reason_class.constantize.create!(store: store, name: 'Wrong size')
      reason_class.constantize.create!(store: store, name: 'Damaged')
    end

    describe 'GET #index' do
      it_behaves_like 'a list without N+1 queries' do
        subject { get :index, as: :json }
      end

      it 'lists active reasons by name' do
        get :index, as: :json

        expect(json_response['data'].pluck('name')).to eq(['Damaged', 'Wrong size'])
      end
    end
  end
end
