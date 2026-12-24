require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Companies::AddressesController, type: :controller do
  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  before do
    Spree::CompanyMembership.create!(company: company, customer: user, role: company.admin_role)
    request.headers.merge!(headers)
  end

  describe 'GET #index' do
    it 'lists the node address book' do
      Spree::Address.create!(
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: company,
        label: 'HQ'
      )

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].sole['label']).to eq('HQ')
    end

    it '404s a node without standing' do
      get :index, params: { company_id: Spree::Company.create!(name: 'Acme Corp 2', store: store).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'creates an owned address for the node' do
      post :create, params: {
        company_id: company.prefixed_id,
        label: 'Plant 2 dock', default_shipping: true,
        first_name: 'Ops', last_name: 'Team', address1: '1 Dock Rd',
        city: 'Springfield', postal_code: '62704', country_code: 'US', state_code: 'IL'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['label']).to eq('Plant 2 dock')
      expect(json_response['is_default_shipping']).to be(true)
      expect(json_response['city']).to eq('Springfield')
      expect(company.reload.default_ship_address_id).to eq(company.addresses.sole.id)
    end
  end
  # A division ships to what it inherits, so its book shows the ancestors'
  # sites as well as its own — the chain checkout accepts an id from.
  describe 'GET #index for a division' do
    it 'includes the addresses it inherits from its ancestors' do
      division = Spree::Company.create!(name: 'Acme Corp 3', store: store, kind: 'division', parent: company)
      inherited = Spree::Address.create!(
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: company,
        label: 'Headquarters'
      )
      own = Spree::Address.create!(
        address1: '3 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: division,
        label: 'Dock 4'
      )

      get :index, params: { company_id: division.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].map { |row| row['id'] }).
        to contain_exactly(own.prefixed_id, inherited.prefixed_id)
      expect(json_response['data'].to_h { |row| [row['id'], row.dig('owner', 'id')] }).
        to eq(own.prefixed_id => division.prefixed_id, inherited.prefixed_id => company.prefixed_id)
    end
  end
  # Reading what you inherit is not the same as editing it. A division member
  # ships to the headquarters address but has no standing over the node that
  # keeps it, so the entry itself — and the defaults it holds — stay the
  # parent's to change.
  describe 'writing an inherited address' do
    let(:division) { Spree::Company.create!(name: 'Acme Corp 4', store: store, kind: 'division', parent: company) }
    let!(:inherited) do
      Spree::Address.create!(
        address1: '4 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: company,
        label: 'Headquarters'
      )
    end

    it 'refuses to edit an ancestor entry through the division' do
      patch :update, params: { company_id: division.prefixed_id, id: inherited.prefixed_id, label: 'Hijacked' },
                     as: :json

      expect(response).to have_http_status(:not_found)
      expect(inherited.reload.label).to eq('Headquarters')
    end

    it 'refuses to delete an ancestor entry through the division' do
      delete :destroy, params: { company_id: division.prefixed_id, id: inherited.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(inherited.reload).to be_persisted
    end

    it 'refuses to move an ancestor default through the division' do
      patch :update, params: { company_id: division.prefixed_id, id: inherited.prefixed_id, default_billing: true },
                     as: :json

      expect(response).to have_http_status(:not_found)
      expect(company.reload.default_bill_address_id).to be_nil
    end
  end
  # Members curate the book from the storefront too, so clearing a default has
  # to work there — not only on the admin surface.
  describe 'PATCH #update clearing a default' do
    let!(:entry) do
      Spree::Address.create!(
        address1: '5 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: company,
        label: 'HQ'
      )
    end

    it 'clears the billing default it holds' do
      company.update!(default_bill_address: entry)

      patch :update, params: { company_id: company.prefixed_id, id: entry.prefixed_id, default_billing: false },
                     as: :json

      expect(response).to have_http_status(:ok)
      expect(company.reload.default_bill_address_id).to be_nil
    end

  end
end
