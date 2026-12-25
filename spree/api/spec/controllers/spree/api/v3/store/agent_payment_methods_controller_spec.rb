require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::AgentPaymentMethodsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:payment_method) { bogus_method('Card', agent_payments_enabled: true) }

  before do
    allow_any_instance_of(Spree::Gateway::Bogus).to receive(:agent_payment_handlers) do |gateway|
      [Spree::AgentPayments::Handler.new(name: 'com.example.payments', id: Spree::AgentPayments::Handler.id_for('example', gateway),
                                         version: '2026-08-25', instruments: [{ type: 'card' }])]
    end
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  def bogus_method(name, **attributes)
    Spree::Gateway::Bogus.create!(name: name, store: store, **attributes)
  end

  def listed_names
    get :index, as: :json
    json_response['data'].pluck('name')
  end

  it 'lists the methods agents can pay with, and their handlers' do
    bogus_method('Switched off')
    bogus_method('Inactive', agent_payments_enabled: true, active: false)
    bogus_method('Staff only', agent_payments_enabled: true, storefront_visible: false)

    expect(listed_names).to eq(['Card'])
    expect(json_response['data'].first['agent_payment_handlers']).to contain_exactly(
      a_hash_including('id' => "example_#{payment_method.prefixed_id}", 'instruments' => [{ 'type' => 'card' }])
    )
  end

  describe 'the list' do
    subject { get :index, as: :json }

    it_behaves_like 'a list without N+1 queries' do
      let!(:other_payment_method) { bogus_method('Other card', agent_payments_enabled: true) }
    end
  end

  it 'stays open to guests where shoppers must sign in, without custom fields' do
    store.default_channel.update!(preferred_storefront_access: 'login_required')
    get :index, params: { expand: 'custom_fields' }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['data'].pluck('name')).to eq(['Card'])
    expect(json_response['data'].first).not_to have_key('custom_fields')
  end

  it 'needs a publishable key' do
    request.headers['X-Spree-Api-Key'] = 'invalid'
    get :index, as: :json

    expect(response).to have_http_status(:unauthorized)
  end
end
