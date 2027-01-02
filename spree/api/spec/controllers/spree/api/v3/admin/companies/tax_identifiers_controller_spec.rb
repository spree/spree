require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Companies::TaxIdentifiersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:vat_number) { eu_vat_number(0) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it 'lists the business registrations' do
      Spree::TaxIdentifier.create!(owner: company, kind: 'eu_vat', value: vat_number)

      get :index, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('txi_')
      expect(row['kind']).to eq('eu_vat')
      expect(row['value']).to eq(vat_number)
    end

    it '404s under another store company' do
      get :index, params: { company_id: Spree::Company.create!(
        name: 'Acme Corp 2',
        store: spree_stores(:other)
      ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    # Phase 3 made a business registration outrank the buyer's; without this
    # endpoint that behaviour was only reachable from a console.
    it 'registers a number against the business' do
      post :create, params: { company_id: company.prefixed_id, kind: 'eu_vat', value: vat_number }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['value']).to eq(vat_number)
      expect(company.tax_identifiers.sole.kind).to eq('eu_vat')
    end

    it 'takes effect on a sale for that business' do
      company_vat_number = eu_vat_number(1)
      Spree::TaxIdentifier.create!(owner: company, kind: 'eu_vat', value: company_vat_number)
      customer = spree_customers(:jane)
      Spree::CompanyMembership.create!(company: company, customer: customer)
      Spree::TaxIdentifier.create!(owner: customer, kind: 'eu_vat', value: eu_vat_number(2))
      cart = spree_carts(:empty).tap { |cart| cart.update!(customer: customer, company: company) }

      expect(cart.resolved_tax_identifier.value).to eq(company_vat_number)
    end

    # The division's purchases read their registration through the legal
    # entity; the division itself holds none.
    it 'refuses a registration on a division node' do
      division = Spree::Company.create!(name: 'Acme Corp 3', store: store, kind: 'division', parent: company)

      post :create, params: { company_id: division.prefixed_id, kind: 'eu_vat', value: vat_number }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'holds one registration per kind' do
      Spree::TaxIdentifier.create!(value: 'DE100000049', owner: company, kind: 'eu_vat')

      post :create, params: { company_id: company.prefixed_id, kind: 'eu_vat',
                              value: eu_vat_number(1) }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'requires a kind and a value' do
      post :create, params: { company_id: company.prefixed_id, kind: 'eu_vat' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    # Format is only checked when a validator is registered for the kind; a
    # stock install registers none, so anything well-formed enough is accepted.
    it 'checks the format when a validator is installed' do
      validator = Class.new(Spree::TaxIdentifiers::Validator::Base) do
        def self.valid_format?(value) = value.to_s.start_with?('DE')
      end
      stub_const('SpecEuVatValidator', validator)

      with_tax_identifier_validator('eu_vat', 'SpecEuVatValidator') do
        post :create, params: { company_id: company.prefixed_id, kind: 'eu_vat', value: '!!' }, as: :json
      end

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    it 'corrects the number' do
      corrected_vat_number = eu_vat_number(1)
      identifier = Spree::TaxIdentifier.create!(owner: company, kind: 'eu_vat', value: vat_number)

      patch :update, params: { company_id: company.prefixed_id, id: identifier.prefixed_id,
                               value: corrected_vat_number }, as: :json

      expect(response).to have_http_status(:ok)
      expect(identifier.reload.value).to eq(corrected_vat_number)
    end
  end

  describe 'DELETE #destroy' do
    it 'removes the registration' do
      identifier = Spree::TaxIdentifier.create!(value: 'DE100000065', owner: company, kind: 'eu_vat')

      delete :destroy, params: { company_id: company.prefixed_id, id: identifier.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(company.tax_identifiers.reload).to be_empty
    end
  end

  describe 'POST #validate' do
    it 'reports when no validator is installed for the kind' do
      identifier = Spree::TaxIdentifier.create!(value: 'DE100000073', owner: company, kind: 'eu_vat')

      post :validate, params: { company_id: company.prefixed_id, id: identifier.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('tax_id_not_validatable')
    end
  end
end
