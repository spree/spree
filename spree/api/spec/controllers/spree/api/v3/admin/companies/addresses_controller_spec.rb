require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Companies::AddressesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the node address book' do
      entry = Spree::Address.create!(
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
      row = json_response['data'].first
      expect(row['id']).to eq(entry.prefixed_id)
      expect(row['label']).to eq('HQ')
      expect(row['address1']).to be_present
    end

    it '404s under another store company' do
      get :index, params: { company_id: Spree::Company.create!(
        name: 'Acme Corp 2',
        store: spree_stores(:other)
      ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    context 'for a division' do
      let!(:division) { Spree::Company.create!(name: 'Acme Corp 3', store: store, kind: 'division', parent: company) }
      let!(:headquarters) do
        Spree::Address.create!(
          address1: '2 Lovely Street',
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
      let!(:dock) do
        Spree::Address.create!(
          address1: '3 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: division,
          label: 'Dock'
        )
      end

      it 'includes the sites inherited from the nodes above it' do
        get :index, params: { company_id: division.prefixed_id }, as: :json

        expect(json_response['data'].map { |row| row['id'] }).
          to contain_exactly(headquarters.prefixed_id, dock.prefixed_id)
      end

      it 'still refuses to rewrite an inherited site' do
        patch :update, params: { company_id: division.prefixed_id, id: headquarters.prefixed_id, label: 'Taken' }, as: :json

        expect(response).to have_http_status(:not_found)
        expect(headquarters.reload.label).to eq('HQ')
      end
    end
  end

  describe 'POST #create' do
    it 'creates an owned address with a label and defaults' do
      post :create, params: {
        company_id: company.prefixed_id,
        label: 'Plant 2 dock',
        default_shipping: true,
        first_name: 'Ops', last_name: 'Team', address1: '1 Dock Rd',
        city: 'Springfield', postal_code: '62704', country_code: 'US', state_code: 'IL'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['label']).to eq('Plant 2 dock')
      expect(json_response['is_default_shipping']).to be(true)
      expect(company.addresses.sole.city).to eq('Springfield')
      expect(company.reload.default_ship_address_id).to eq(company.addresses.sole.id)
    end

    # The node points at one address per kind, so promoting a new entry moves
    # the pointer — there is no previous flag left to contradict it.
    it 'moves the default to the new entry' do
      previous = Spree::Address.create!(
        address1: '4 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 4',
        owner: company
      )
      company.update!(default_ship_address: previous)

      post :create, params: {
        company_id: company.prefixed_id,
        default_shipping: true,
        first_name: 'A', last_name: 'B', address1: '2 Way', city: 'Metropolis',
        postal_code: '10001', country_code: 'US', state_code: 'NY'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(company.reload.default_ship_address_id).not_to eq(previous.id)
      expect(json_response['is_default_shipping']).to be(true)
    end

    # A company address names no person: the node names itself.
    it 'accepts an entry with no contact name' do
      post :create, params: {
        company_id: company.prefixed_id,
        label: 'Warehouse',
        address1: '9 Depot Way', city: 'Springfield',
        postal_code: '62704', country_code: 'US', state_code: 'IL'
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(company.addresses.sole.first_name).to be_blank
    end
  end
  describe 'PATCH #update' do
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

    it 'promotes an entry to the node default' do
      patch :update, params: { company_id: company.prefixed_id, id: entry.prefixed_id, default_billing: true },
                     as: :json

      expect(response).to have_http_status(:ok)
      expect(company.reload.default_bill_address_id).to eq(entry.id)
    end

    # The three-state rule itself is proved once, against both owner types,
    # in the HasAddressBook spec; this only shows the flag reaches the model.
    it 'clears the default it holds' do
      company.update!(default_bill_address: entry)

      patch :update, params: { company_id: company.prefixed_id, id: entry.prefixed_id, default_billing: false },
                     as: :json

      expect(response).to have_http_status(:ok)
      expect(company.reload.default_bill_address_id).to be_nil
    end
  end
end
