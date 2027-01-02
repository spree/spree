require 'spec_helper'

RSpec.describe 'Store company addresses', type: :request do
  include_context 'API v3 Store authenticated'

  let(:division) do
    Spree::Company.create!(name: 'East Coast', kind: 'division', store: store, parent: Spree::Company.create!(name: 'Acme Corp', store: store))
  end
  let!(:membership) { Spree::CompanyMembership.create!(company: division, customer: user, role: division.admin_role) }
  let(:template) do
    Spree::Address.create!(
      address1: '1 Lovely Street',
      city: 'New York',
      country_code: 'US',
      state_code: 'NY',
      postal_code: '10118',
      company: 'Company',
      phone: '555-555-0199',
      label: 'Site 1',
      owner: division.parent
    )
  end

  def create_entry(label)
    post "/api/v3/store/companies/#{division.prefixed_id}/addresses",
         params: {
           label: label, first_name: 'Ada', last_name: 'Lovelace',
           address1: '350 Fifth Avenue', city: 'New York', postal_code: '10118',
           country_code: template.country.iso, state_code: template.state.abbr, phone: '+12125551234',
           default_shipping: true, default_billing: true
         },
         headers: headers, as: :json

    expect(response).to have_http_status(:created)
    response.parsed_body['id']
  end

  def delete_entry(id)
    delete "/api/v3/store/companies/#{division.prefixed_id}/addresses/#{id}", headers: headers, as: :json
    expect(response).to have_http_status(:no_content)
  end

  describe 'DELETE /api/v3/store/companies/:company_id/addresses/:id' do
    # A deleted default must not leave the node pointing at a row that is gone:
    # a remaining entry takes the slot, as in a customer's book, or the slot clears.
    it 'clears the defaults when the only entry is deleted' do
      delete_entry(create_entry('Dock C'))

      division.reload
      expect(division.default_bill_address_id).to be_nil
      expect(division.default_ship_address_id).to be_nil
    end

    it 'hands the defaults to a remaining entry' do
      remaining = Spree::Address.find_by_prefix_id!(create_entry('Dock B'))
      delete_entry(create_entry('Dock C'))

      division.reload
      expect(division.default_bill_address_id).to eq(remaining.id)
      expect(division.default_ship_address_id).to eq(remaining.id)
    end
  end
end
